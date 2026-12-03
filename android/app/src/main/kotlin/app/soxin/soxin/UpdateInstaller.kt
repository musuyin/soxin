package app.soxin.soxin

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateFileProvider : FileProvider()

internal class UpdateInstaller(private val activity: MainActivity) {
    private val packages get() = activity.packageManager
    private val appId get() = activity.packageName

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "app.soxin.soxin/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "installed" -> complete(result) {
                    val version = packages.getPackageInfo(appId, 0).versionName
                    mapOf("version" to version, "abis" to Build.SUPPORTED_ABIS.toList())
                }
                "openInstallSettings" -> complete(result) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        activity.startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$appId"))
                        )
                    }
                    null
                }
                "install" -> install(call.argument<String>("path"), call.argument<String>("version"), result)
                else -> result.notImplemented()
            }
        }
    }

    private fun install(path: String?, version: String?, result: MethodChannel.Result) {
        Thread {
            try {
                val archive = verifiedArchive(path, version)
                activity.runOnUiThread {
                    complete(result) {
                        check(!activity.isDestroyed && !activity.isFinishing) { "请返回应用后重试安装。" }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packages.canRequestPackageInstalls()) {
                            return@complete "permissionRequired"
                        }
                        val uri = FileProvider.getUriForFile(activity, "$appId.updates", archive)
                        activity.startActivity(
                            Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                        )
                        "started"
                    }
                }
            } catch (error: Exception) {
                activity.runOnUiThread { fail(result, error) }
            }
        }.start()
    }

    @Suppress("DEPRECATION")
    private fun verifiedArchive(path: String?, version: String?): File {
        val root = File(activity.cacheDir, "soxin-updates").canonicalFile
        val archive = File(path ?: "").canonicalFile
        check(archive.path.startsWith(root.path + File.separator) && archive.name == "SoXin.apk" && archive.isFile) {
            "下载的安装包已失效，请重新下载。"
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val current = packages.getPackageInfo(appId, flags)
        val update = packages.getPackageArchiveInfo(archive.path, flags)
        check(update != null && update.packageName == appId && update.versionName == version &&
            versionCode(update) > versionCode(current)) {
            "安装包的应用标识或版本与更新信息不符。"
        }
        val installedSigners = signers(current)
        check(installedSigners.isNotEmpty() && installedSigners == signers(update)) {
            "安装包签名与当前应用不一致。"
        }
        return archive
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Set<String> {
        val certificates = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            info.signatures
        }
        return certificates.orEmpty().map { it.toCharsString() }.toSet()
    }

    private fun complete(result: MethodChannel.Result, action: () -> Any?) {
        try {
            result.success(action())
        } catch (error: Exception) {
            fail(result, error)
        }
    }

    private fun fail(result: MethodChannel.Result, error: Exception) {
        val message = when (error) {
            is ActivityNotFoundException -> "此设备没有可用的安装器或授权页面。"
            is IllegalStateException -> error.message ?: "安装包无法验证。"
            else -> "无法打开安卓安装流程，请重试。"
        }
        result.error("update", message, null)
    }
}
