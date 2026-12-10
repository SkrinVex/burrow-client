package com.SkrinVex.Burrow

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.MethodChannel
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.json.JSONObject

/**
 * Пуши через FCM без Flutter-плагинов Firebase: уведомление рисуется здесь же,
 * без запуска Flutter, — так быстрее и надёжнее на прошивках, которые душат фон.
 *
 * Сервер шифрует содержимое пуша ключом устройства (push_key, AES-256-GCM),
 * шлюз и Google видят только шифротекст.
 */
object PushBridge {
    const val CHANNEL = "burrow/fcm"
    const val EXTRA_CHAT = "burrow_chat"
    private const val PREFS = "burrow_push"
    private const val AAD = "burrow-push-key-v1"

    /** Приложение на экране: тогда сообщения приходят по сокету, пуш не нужен. */
    @Volatile var foreground = false
    @Volatile var channel: MethodChannel? = null

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Firebase настроен в этой сборке (есть google-services.json). */
    fun available(ctx: Context): Boolean = FirebaseApp.getApps(ctx).isNotEmpty()

    fun token(ctx: Context, result: MethodChannel.Result) {
        if (!available(ctx)) return result.success(null)
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { t ->
                // Нет сервисов Google или сети — значит, FCM не подходит.
                result.success(if (t.isSuccessful) t.result else null)
            }
        } catch (e: Exception) {
            result.success(null)
        }
    }

    /** Ключ шифрования пушей: создаётся один раз и живёт до выхода из аккаунта. */
    fun key(ctx: Context, server: String): String {
        val p = prefs(ctx)
        var k = p.getString("key", null)
        if (k == null) {
            val raw = ByteArray(32).also { SecureRandom().nextBytes(it) }
            k = Base64.encodeToString(raw, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        }
        p.edit().putString("key", k).putString("server", server).apply()
        return k!!
    }

    fun forget(ctx: Context) {
        prefs(ctx).edit().clear().apply()
        if (available(ctx)) {
            try {
                FirebaseMessaging.getInstance().deleteToken()
            } catch (_: Exception) {}
        }
    }

    fun onNewToken(token: String) {
        Handler(Looper.getMainLooper()).post { channel?.invokeMethod("token", token) }
    }

    fun openChat(chatId: String) {
        channel?.invokeMethod("openChat", chatId)
    }

    data class Payload(val chatId: String, val mention: Boolean)

    fun decode(ctx: Context, data: Map<String, String>): Payload? {
        val p = prefs(ctx)
        val key = p.getString("key", null) ?: return null // вышли из аккаунта
        val enc = data["enc"] ?: return null // без шифра не принимаем
        val json = try {
            val raw = Base64.decode(enc, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
            val k = Base64.decode(key, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, SecretKeySpec(k, "AES"), GCMParameterSpec(128, raw, 0, 12))
            c.updateAAD(AAD.toByteArray())
            JSONObject(String(c.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8))
        } catch (e: Exception) {
            return null
        }
        if (json.optString("server") != p.getString("server", null)) return null
        val chat = json.optString("chat_id")
        if (chat.isEmpty()) return null
        return Payload(chat, json.optBoolean("mention"))
    }

    /** Тот же номер уведомления, что в Dart (Notifications.idFor): FNV-1a. */
    fun notificationId(chatId: String): Int {
        var h = 0x811c9dc5.toInt()
        for (b in chatId.toByteArray(Charsets.UTF_8)) {
            h = h xor (b.toInt() and 0xff)
            h *= 0x01000193
        }
        return h and 0x7fffffff
    }

    fun show(ctx: Context, p: Payload) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = if (p.mention) "mentions" else "messages"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    channelId,
                    if (p.mention) "Упоминания" else "Сообщения",
                    NotificationManager.IMPORTANCE_HIGH,
                ),
            )
        }
        val id = notificationId(p.chatId)
        val open = Intent(ctx, MainActivity::class.java)
            .putExtra(EXTRA_CHAT, p.chatId)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pi = PendingIntent.getActivity(
            ctx, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channelId) else Notification.Builder(ctx)
        b.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Burrow")
            .setContentText(if (p.mention) "Вас упомянули" else "Новое сообщение")
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(pi)
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < 26) b.setPriority(Notification.PRIORITY_HIGH)
        try {
            nm.notify(id, b.build())
        } catch (_: SecurityException) {
            // Уведомления запрещены пользователем.
        }
    }
}
