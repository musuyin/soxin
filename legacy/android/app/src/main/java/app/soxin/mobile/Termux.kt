package app.soxin.mobile

import android.app.Activity
import android.app.PendingIntent
import android.content.*
import android.net.Uri
import android.os.Build
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

enum class Operation { PROBE, DEPENDENCIES, INSTALL, START, SYNC, LOGIN, CHECK }
data class CommandOutcome(val code: Int, val status: String)
class CommandResult : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.data?.lastPathSegment ?: return
        val result = intent.getBundleExtra("result") ?: return
        // Termux reports command execution status and shell exit code separately.
        val code = if (result.getInt("err", Activity.RESULT_CANCELED) == Activity.RESULT_OK) {
            result.getInt("exitCode", -1)
        } else {
            -1
        }
        pending.remove(id)?.complete(CommandOutcome(code, result.getString("stdout").orEmpty().trim().takeLast(150)))
    }
    companion object { val pending = ConcurrentHashMap<String, CompletableFuture<CommandOutcome>>() }
}

object Termux {
    const val permission = "com.termux.permission.RUN_COMMAND"
    fun release(c: Context) = c.assets.open("release").bufferedReader().use { it.readText().trim() }
    @Synchronized fun key(c: Context): String {
        val prefs = c.getSharedPreferences("device", Context.MODE_PRIVATE)
        return prefs.getString("key", null) ?: UUID.randomUUID().toString().also {
            check(prefs.edit().putString("key", it).commit())
        }
    }
    fun run(c: Context, op: Operation, ready: (() -> Boolean)? = null): CommandOutcome {
        val id = UUID.randomUUID().toString()
        val future = CompletableFuture<CommandOutcome>()
        val receiver = Intent(c, CommandResult::class.java).setData(Uri.parse("soxin://result/$id"))
        val flags = PendingIntent.FLAG_ONE_SHOT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(c, 0, receiver, flags)
        val script = c.assets.open(op.name.lowercase(java.util.Locale.ROOT) + ".sh").bufferedReader().use { it.readText() }
        val args = mutableListOf("-c", script, "soxin")
        if (op == Operation.INSTALL) args.addAll(listOf(c.applicationInfo.sourceDir, release(c), key(c)))
        if (op == Operation.START) args.add(release(c))
        val command = Intent("com.termux.RUN_COMMAND").apply {
            setClassName("com.termux", "com.termux.app.RunCommandService")
            putExtra("com.termux.RUN_COMMAND_PATH", "/data/data/com.termux/files/usr/bin/bash")
            putExtra("com.termux.RUN_COMMAND_ARGUMENTS", args.toTypedArray())
            putExtra("com.termux.RUN_COMMAND_BACKGROUND", op != Operation.LOGIN)
            putExtra("com.termux.RUN_COMMAND_PENDING_INTENT", callback)
        }
        CommandResult.pending[id] = future
        var commandStillRunning = false
        try {
            checkNotNull(c.startForegroundService(command))
            if (ready != null) {
                val deadline = System.nanoTime() + TimeUnit.MINUTES.toNanos(7)
                while (System.nanoTime() < deadline) {
                    try {
                        return future.get(1, TimeUnit.SECONDS)
                    } catch (_: TimeoutException) {
                        if (ready()) {
                            commandStillRunning = true
                            return CommandOutcome(0, "Started")
                        }
                    }
                }
                throw IllegalStateException("SoXin runtime did not become ready. Check the Termux service log.")
            }
            return future.get(if (op == Operation.PROBE) 20L else 540L, TimeUnit.SECONDS)
        } finally {
            CommandResult.pending.remove(id)
            if (!commandStillRunning) callback.cancel()
        }
    }
}
