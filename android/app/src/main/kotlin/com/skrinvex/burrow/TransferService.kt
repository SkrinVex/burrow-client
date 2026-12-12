package com.skrinvex.burrow

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Пока отправляется файл, приложение держит службу с уведомлением «Отправка файла»:
 * без неё Android может остановить свёрнутое приложение, и загрузка оборвётся.
 * Сама загрузка идёт во Flutter; служба только не даёт процессу уснуть и показывает прогресс.
 */
class TransferService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    // Android 15: дневной лимит фоновой передачи исчерпан — останавливаемся сами.
    override fun onTimeout(startId: Int, fgsType: Int) {
        running = false
        requested = false
        stopForegroundCompat()
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            running = false
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "Отправка файла"
        val progress = intent?.getIntExtra(EXTRA_PROGRESS, -1) ?: -1
        val n = build(this, text, progress)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, n)
        }
        running = true
        return START_NOT_STICKY
    }

    // Пользователь смахнул приложение из недавних — загрузка всё равно умерла вместе с ним.
    override fun onTaskRemoved(rootIntent: Intent?) {
        running = false
        stopForegroundCompat()
        stopSelf()
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    companion object {
        private const val ID = 7301
        private const val CHANNEL_ID = "transfers"
        private const val EXTRA_TEXT = "text"
        private const val EXTRA_PROGRESS = "progress"
        private const val ACTION_STOP = "stop"

        @Volatile private var running = false

        // Службу попросили запустить; onStartCommand ещё может не успеть прийти.
        @Volatile private var requested = false

        fun update(ctx: Context, text: String, progress: Int) {
            if (running) {
                // Служба уже идёт — только обновляем уведомление (запускать службу из фона нельзя).
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(ID, build(ctx, text, progress))
                return
            }
            requested = true
            val i = Intent(ctx, TransferService::class.java)
                .putExtra(EXTRA_TEXT, text)
                .putExtra(EXTRA_PROGRESS, progress)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) ctx.startForegroundService(i) else ctx.startService(i)
            } catch (_: Exception) {
                // Запуск службы из фона запрещён (Android 12+) — загрузка просто идёт без неё.
                requested = false
            }
        }

        fun stop(ctx: Context) {
            // Остановка встаёт в очередь за запуском: даже если onStartCommand ещё
            // не пришёл, служба запустится и сразу остановится, а не повиснет.
            if (!running && !requested) return
            requested = false
            try {
                ctx.startService(Intent(ctx, TransferService::class.java).setAction(ACTION_STOP))
            } catch (_: Exception) {
            }
        }

        private fun build(ctx: Context, text: String, progress: Int): Notification {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CHANNEL_ID) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "Отправка файлов", NotificationManager.IMPORTANCE_LOW).apply {
                        description = "Пока файл отправляется в свёрнутом приложении"
                        setShowBadge(false)
                    },
                )
            }
            val open = PendingIntent.getActivity(
                ctx, 0,
                Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(ctx, CHANNEL_ID)
            else @Suppress("DEPRECATION") Notification.Builder(ctx)
            return b.setSmallIcon(R.drawable.ic_stat_burrow)
                .setColor(0xFFFF8A3D.toInt())
                .setContentTitle(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(open)
                .setProgress(100, progress.coerceIn(0, 100), progress < 0)
                .build()
        }
    }
}
