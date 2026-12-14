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
    private var cameraRecorder: VideoNoteRecorder? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val target = intent?.let(PushBridge::target)
        // Движок общий и переживает Activity: если Dart уже запущен, он не спросит
        // launchChat ещё раз — открываем чат сразу.
        if (target != null && dartReady) PushBridge.openChat(target) else launchChat = target
        ShareBridge.handleIntent(applicationContext, intent, deliverNow = false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        VoiceAudioPlayer.attach(applicationContext, flutterEngine)
        ClipboardBridge.attach(applicationContext, flutterEngine)
        ShareBridge.attach(applicationContext, flutterEngine)
        MediaMetaBridge.attach(applicationContext, flutterEngine)
        MediaStoreBridge.attach(applicationContext, flutterEngine)
        cameraRecorder = VideoNoteRecorder(applicationContext, flutterEngine).apply {
            setActivity(this@MainActivity)
        }
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PushBridge.CHANNEL)
        PushBridge.channel = ch
        // Контекст приложения, а не Activity: обработчик живёт вместе с движком, дольше неё.
        val app = applicationContext
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(PushBridge.available(app))
                "token" -> PushBridge.token(app, result)
                "key" -> result.success(
                    PushBridge.key(app, call.argument<String>("server") ?: "", call.argument<String>("user") ?: ""),
                )
                "dropAccount" -> {
                    PushBridge.dropAccount(app, call.argument<String>("server") ?: "", call.argument<String>("user") ?: "")
                    result.success(null)
                }
                "forget" -> {
                    PushBridge.forget(app)
                    result.success(null)
                }
                "launchChat" -> {
                    dartReady = true
                    result.success(launchChat)
                    launchChat = null
                }
                "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                "setPreview" -> {
                    PushBridge.setPreview(app, call.argument<Boolean>("on") ?: true)
                    result.success(null)
                }
                "transfer" -> {
                    TransferService.update(app, call.argument<String>("text") ?: "Отправка файла", call.argument<Int>("progress") ?: -1)
                    result.success(null)
                }
                "transferDone" -> {
                    TransferService.stop(app)
                    result.success(null)
                }
                "clearChat" -> {
                    PushBridge.clearChat(app, call.argument<String>("chat") ?: "")
                    result.success(null)
                }
                "syncAccount" -> {
                    PushBridge.syncAccount(
                        app,
                        call.argument<String>("server") ?: "",
                        call.argument<String>("user") ?: "",
                        call.argument<String>("apiBase") ?: "",
                        call.argument<String>("token") ?: "",
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        PushBridge.channel = null
        ShareBridge.detach()
        MediaMetaBridge.detach()
        MediaStoreBridge.detach()
        cameraRecorder?.detach()
        cameraRecorder = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (cameraRecorder?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        PushBridge.target(intent)?.let { PushBridge.openChat(it) }
        ShareBridge.handleIntent(applicationContext, intent, deliverNow = true)
    }

    companion object {
        /// Dart уже спросил launchChat — дальше чаты из уведомлений открываются через openChat.
        @Volatile
        var dartReady = false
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
