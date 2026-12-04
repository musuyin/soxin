package app.soxin.soxin

import android.content.Intent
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
                    else -> result.notImplemented()
                }
            }
    }
}
