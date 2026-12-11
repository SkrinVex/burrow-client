package com.skrinvex.burrow

import android.content.Intent
import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// AudioServiceActivity — та же FlutterActivity, но с общим движком для фонового
// воспроизведения голосовых (уведомление с паузой работает и при свёрнутом приложении).
class MainActivity : AudioServiceActivity() {
    private var launchChat: Map<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        launchChat = intent?.let(PushBridge::target)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PushBridge.CHANNEL)
        PushBridge.channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(PushBridge.available(this))
                "token" -> PushBridge.token(this, result)
                "key" -> result.success(
                    PushBridge.key(this, call.argument<String>("server") ?: "", call.argument<String>("user") ?: ""),
                )
                "dropAccount" -> {
                    PushBridge.dropAccount(this, call.argument<String>("server") ?: "", call.argument<String>("user") ?: "")
                    result.success(null)
                }
                "forget" -> {
                    PushBridge.forget(this)
                    result.success(null)
                }
                "launchChat" -> {
                    result.success(launchChat)
                    launchChat = null
                }
                "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                "setPreview" -> {
                    PushBridge.setPreview(this, call.argument<Boolean>("on") ?: true)
                    result.success(null)
                }
                "transfer" -> {
                    TransferService.update(this, call.argument<String>("text") ?: "Отправка файла", call.argument<Int>("progress") ?: -1)
                    result.success(null)
                }
                "transferDone" -> {
                    TransferService.stop(this)
                    result.success(null)
                }
                "clearChat" -> {
                    PushBridge.clearChat(this, call.argument<String>("chat") ?: "")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        PushBridge.channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        PushBridge.target(intent)?.let { PushBridge.openChat(it) }
    }

    override fun onResume() {
        super.onResume()
        PushBridge.foreground = true
    }

    override fun onPause() {
        PushBridge.foreground = false
        super.onPause()
    }
}
