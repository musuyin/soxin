package app.soxin.soxin

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        UpdateInstaller(this).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.soxin.soxin/chat_background")
            .setMethodCallHandler { call, result ->
                val intent = Intent(this, ChatBackgroundService::class.java)
                when (call.method) {
                    "start" -> try {
                        ContextCompat.startForegroundService(this, intent)
                        requestReplyNotifications()
                        result.success(null)
                    } catch (error: IllegalStateException) {
                        result.error("background_unavailable", null, null)
                    } catch (error: SecurityException) {
                        result.error("background_unavailable", null, null)
                    }
                    "stop" -> {
                        stopService(intent)
                        result.success(null)
                    }
                    "replyReady" -> {
                        (call.arguments as? String)?.let(::notifyReply)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun requestReplyNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) return
        val preferences = getSharedPreferences("notifications", MODE_PRIVATE)
        if (preferences.getBoolean("reply_permission_requested", false)) return
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 43)
        preferences.edit().putBoolean("reply_permission_requested", true).apply()
    }

    private fun notifyReply(turn: String) {
        val manager = getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        val channelId = "chat_reply_ready"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "对话回复", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        val openChat = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle("SoXin 已收到回复")
            .setContentText("打开 SoXin 查看对话")
            .setContentIntent(PendingIntent.getActivity(this, 0, openChat, PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
            .build()
        manager.notify(turn, 43, notification)
    }
}
