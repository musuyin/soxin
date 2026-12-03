package app.soxin.mobile

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.WorkManager
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class SetupTest {
    private val context: Context get() = InstrumentationRegistry.getInstrumentation().targetContext
    @Test fun releaseMatchesBundledService() {
        val digest=MessageDigest.getInstance("SHA-256")
        context.assets.open("service.tgz").use { stream ->
            val buffer=ByteArray(32768)
            while(true) {
                val n=stream.read(buffer)
                if(n<0) break
                digest.update(buffer,0,n)
            }
        }
        assertEquals(Termux.release(context),digest.digest().joinToString("") { "%02x".format(it) })
    }
    @Test fun bridgeDeclaresPermissionAndPrivateCallback() {
        val pm=context.packageManager
        assertTrue(pm.getPackageInfo(context.packageName,PackageManager.GET_PERMISSIONS).requestedPermissions.orEmpty().contains(Termux.permission))
        assertFalse(pm.getReceiverInfo(ComponentName(context,CommandResult::class.java),0).exported)
    }
    @Test fun termuxBridgePreservesTheShellExitCode() {
        for ((bridgeStatus, shellExit, expected) in listOf(
            Triple(Activity.RESULT_OK, 0, 0),
            Triple(Activity.RESULT_OK, 2, 2),
            Triple(Activity.RESULT_CANCELED, 0, -1)
        )) {
            val id = UUID.randomUUID().toString()
            val callback = CompletableFuture<CommandOutcome>()
            CommandResult.pending[id] = callback
            val reply = Intent().setData(Uri.parse("soxin://result/$id"))
            reply.putExtra("result", Bundle().apply {
                putInt("err", bridgeStatus)
                putInt("exitCode", shellExit)
                putString("stdout", "Fixture")
            })
            CommandResult().onReceive(context, reply)
            assertEquals(CommandOutcome(expected, "Fixture"), callback.get(1, TimeUnit.SECONDS))
        }
    }
    @Test fun repeatedSchedulingKeepsOneDailyJob() {
        val manager=WorkManager.getInstance(context)
        try {
            DailySync.schedule(context)
            DailySync.schedule(context)
            assertEquals(1,manager.getWorkInfosForUniqueWork("memory-daily").get().count { !it.state.isFinished })
        } finally { manager.cancelUniqueWork("memory-daily").result.get();manager.cancelUniqueWork("memory-catchup").result.get() }
    }
}
