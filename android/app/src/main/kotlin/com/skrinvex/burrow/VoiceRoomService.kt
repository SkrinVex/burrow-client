package com.skrinvex.burrow

import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** The existing Flutter engine owns WebRTC. Never restart a call from an intent. */
class VoiceRoomService : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var owner: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private fun notification(key: String): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, ID, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP), flags)
        fun button(action: String, text: String): Notification.Action {
            val command = Intent(this, VoiceRoomService::class.java).setAction(action)
                .setData(Uri.parse("burrow-room://control/$key"))
            return Notification.Action.Builder(R.drawable.ic_stat_burrow, text,
                PendingIntent.getService(this, ID, command, flags)).build()
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Голосовые комнаты",
                NotificationManager.IMPORTANCE_LOW).apply { setSound(null, null); setShowBadge(false) })
            Notification.Builder(this, CHANNEL)
        } else Notification.Builder(this)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        if (enabled) builder.addAction(if (mic) button("mute", "Выключить микрофон") else button("unmute", "Включить микрофон"))
        builder.addAction(button("leave", "Выйти"))
        return builder.setSmallIcon(R.drawable.ic_stat_burrow)
            .setContentTitle("Голосовая комната · $title").setContentText(status)
            .setContentIntent(open).setCategory(Notification.CATEGORY_CALL)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setOnlyAlertOnce(true)
            .setOngoing(true).setShowWhen(false).build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val key = active
        if (key == null || bridge == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (intent?.action != null) {
            if (intent.data?.lastPathSegment == key) {
                when (intent.action) {
                    "mute", "unmute", "leave" -> bridge?.invokeMethod(intent.action!!, key)
                }
            }
            return START_NOT_STICKY
        }
        owner = key
        try {
            val n = notification(key)
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else startForeground(ID, n)
            if (wake == null) {
                wake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Burrow:VoiceRoom").apply { acquire() }
            }
            running = this
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if ((Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) ||
                (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE)) {
                bridge?.invokeMethod("hidden", key)
            }
        } catch (_: Exception) {
            bridge?.invokeMethod("failed", key)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        bridge?.invokeMethod("leave", owner)
        stopSelf()
    }

    override fun onDestroy() {
        if (running === this) running = null
        wake?.let { if (it.isHeld) it.release() }
        if (owner != null && active == owner) {
            active = null
            bridge?.invokeMethod("failed", owner)
        }
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "voice_rooms"
        private const val ID = 0x425652
        private var active: String? = null
        private var bridge: MethodChannel? = null
        private var running: VoiceRoomService? = null
        private var title = ""
        private var status = ""
        private var mic = false
        private var enabled = false

        fun bind(context: Context, messenger: BinaryMessenger) {
            bridge = MethodChannel(messenger, "burrow/voice_room").apply {
                setMethodCallHandler { call, result ->
                    val key = call.argument<String>("key")
                    if (key == null) {
                        result.error("key", "Missing session", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(context, VoiceRoomService::class.java)
                    when (call.method) {
                        "stop" -> if (key == active) {
                            active = null
                            running = null
                            context.stopService(intent)
                        }
                        "show" -> {
                            val start = key != active
                            active = key
                            title = call.argument<String>("title").orEmpty().take(100)
                            status = call.argument<String>("status").orEmpty()
                            mic = call.argument<Boolean>("mic") == true
                            enabled = call.argument<Boolean>("enabled") == true
                            try {
                                if (start) {
                                    if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                                    else context.startService(intent)
                                } else running?.let {
                                    (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(ID, it.notification(key))
                                }
                            } catch (_: Exception) {
                                active = null
                                context.stopService(intent)
                                result.error("service", "Voice service unavailable", null)
                                return@setMethodCallHandler
                            }
                        }
                        else -> { result.notImplemented(); return@setMethodCallHandler }
                    }
                    result.success(null)
                }
            }
        }
    }
}
