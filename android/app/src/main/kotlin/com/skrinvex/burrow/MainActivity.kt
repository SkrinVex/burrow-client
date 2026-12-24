package com.skrinvex.burrow

import android.content.Intent
import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// AudioServiceActivity — та же FlutterActivity, но с общим движком для фонового
// воспроизведения голосовых (уведомление с паузой работает и при свёрнутом приложении).
class MainActivity : AudioServiceActivity() {
    private var shareChannel: MethodChannel? = null
    private var launchChat: Map<String, String>? = null
    private var updateChannel: MethodChannel? = null
    private var cameraRecorder: VideoNoteRecorder? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val target = intent?.let(PushBridge::target)
        val messenger = flutterEngine?.dartExecutor?.binaryMessenger
        // Движок общий и переживает Activity: если текущий Dart уже готов,
        // открываем экран сразу, иначе сохраняем для Fcm.launchChat().
        if (target != null && messenger != null && readyMessenger === messenger) {
            PushBridge.openChat(target)
        } else {
            launchChat = target
        }
        if (savedInstanceState == null) ShareBridge.handleIntent(applicationContext, intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        updateChannel = UpdateFileProvider.bind(this, flutterEngine.dartExecutor.binaryMessenger)
        VoiceAudioPlayer.attach(applicationContext, flutterEngine)
        ClipboardBridge.attach(applicationContext, flutterEngine)
        shareChannel = ShareBridge.attach(flutterEngine)
        MediaMetaBridge.attach(applicationContext, flutterEngine)
        MediaStoreBridge.attach(applicationContext, flutterEngine)
        cameraRecorder = VideoNoteRecorder(applicationContext, flutterEngine).apply {
            setActivity(this@MainActivity)
        }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        VoiceRoomService.bind(applicationContext, messenger)
        val ch = MethodChannel(messenger, PushBridge.CHANNEL)
        PushBridge.channel = ch
        // Контекст приложения, а не Activity: обработчик живёт вместе с движком, дольше неё.
        val app = applicationContext
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "conversation" -> PushBridge.localConversation(
                    app, call.argument<String>("key") ?: "", call.argument<String>("title") ?: "",
                    call.argument<String>("path") ?: "", result,
                )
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
                    readyMessenger = messenger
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
                        call.argument<String>("accountId") ?: "",
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updateChannel?.setMethodCallHandler(null)
        updateChannel = null
        if (readyMessenger === flutterEngine.dartExecutor.binaryMessenger) {
            readyMessenger = null
        }
        PushBridge.channel = null
        ShareBridge.detach(shareChannel)
        shareChannel = null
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
        PushBridge.target(intent)?.let { target ->
            val messenger = flutterEngine?.dartExecutor?.binaryMessenger
            if (messenger != null && readyMessenger === messenger) {
                PushBridge.openChat(target)
            } else {
                launchChat = target
            }
        }
        ShareBridge.handleIntent(applicationContext, intent)
    }

    companion object {
        /// Текущий движок с инициализированным Fcm — последующие нажатия идут через openChat.
        @Volatile
        private var readyMessenger: BinaryMessenger? = null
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
