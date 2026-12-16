package com.skrinvex.burrow

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Доступ только к установщикам в cache/updates, по временному разрешению чтения. */
class UpdateFileProvider : FileProvider() {
    companion object {
        fun bind(activity: Activity, messenger: BinaryMessenger): MethodChannel {
            val channel = MethodChannel(messenger, "burrow/updates")
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "canInstall" -> result.success(
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                                activity.packageManager.canRequestPackageInstalls(),
                        )
                        "requestPermission" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                activity.startActivity(
                                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
                                )
                            }
                            result.success(null)
                        }
                        "install" -> {
                            val apk = File(call.arguments as String).canonicalFile
                            require(apk.isFile && apk.extension == "apk")
                            require(apk.parentFile?.parentFile == File(activity.cacheDir, "updates").canonicalFile)
                            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
                            activity.startActivity(
                                Intent(Intent.ACTION_VIEW)
                                    .setDataAndType(uri, "application/vnd.android.package-archive")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                            )
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("install_failed", e.message, null)
                }
            }
            return channel
        }
    }
}
