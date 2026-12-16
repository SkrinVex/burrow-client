package com.skrinvex.burrow

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.os.PersistableBundle
import java.util.concurrent.Executors
import android.app.RemoteInput
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import java.io.File
import org.json.JSONArray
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
    const val EXTRA_SERVER = "burrow_server"
    const val EXTRA_TO = "burrow_to"
    private const val EXTRA_OPEN = "burrow_open"
    private const val EXTRA_REPORT = "burrow_report"
    private const val PREFS = "burrow_push"
    private const val CRED_PREFS = "burrow_push_creds"
    private const val KEYSTORE_ALIAS = "burrow_push_cred_key"
    private const val AAD = "burrow-push-key-v1"

    /** Приложение на экране: тогда сообщения приходят по сокету, пуш не нужен. */
    @Volatile var foreground = false
    @Volatile var channel: MethodChannel? = null

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun credPrefs(ctx: Context) = ctx.getSharedPreferences(CRED_PREFS, Context.MODE_PRIVATE)

    fun keyFor(chatId: String, server: String, to: String) =
        if (to.isEmpty()) chatId else "$server/$to/$chatId"

    fun cancelChatNotification(ctx: Context, key: String) {
        clearChat(ctx, key)
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(notificationId(key))
    }

    private fun credKey(): SecretKey? {
        if (Build.VERSION.SDK_INT < 23) return null
        return try {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (ks.getKey(KEYSTORE_ALIAS, null) as? SecretKey) ?: run {
                val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                kg.init(
                    KeyGenParameterSpec.Builder(
                        KEYSTORE_ALIAS,
                        KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                    )
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256)
                        .build(),
                )
                kg.generateKey()
            }
        } catch (_: Exception) {
            null
        }
    }

    /** Сохраняет адрес API и токен аккаунта в AndroidKeyStore AES-256-GCM для фоновых ответов из уведомления. */
    fun syncAccount(ctx: Context, server: String, user: String, apiBase: String, token: String, accountId: String) {
        if (server.isEmpty() || user.isEmpty() || apiBase.isEmpty() || token.isEmpty()) return
        val folder = accountId.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        if (folder.isNotEmpty()) {
            prefs(ctx).edit().putString("media:$server|$user", if (folder.startsWith(".")) "_$folder" else folder).apply()
        }
        val k = credKey() ?: return
        try {
            val payload = JSONObject().put("api", apiBase).put("tok", token).toString().toByteArray(Charsets.UTF_8)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, k)
            val iv = cipher.iv
            val ct = cipher.doFinal(payload)
            val packed = ByteArray(iv.size + ct.size)
            System.arraycopy(iv, 0, packed, 0, iv.size)
            System.arraycopy(ct, 0, packed, iv.size, ct.size)
            credPrefs(ctx).edit().putString("c:$server|$user", Base64.encodeToString(packed, Base64.NO_WRAP)).apply()
        } catch (_: Exception) {}
    }

    /** Извлекает (apiBase, token) для фонового POST из уведомления; null если нет или не найдено. */
    fun getAccountCreds(ctx: Context, server: String, to: String): Pair<String, String>? {
        val k = credKey() ?: return null
        val cp = credPrefs(ctx)
        val encoded = if (to.isNotEmpty()) {
            cp.getString("c:$server|$to", null)
        } else {
            val entry = cp.all.entries.firstOrNull { it.key.startsWith("c:$server|") && it.value is String }
            entry?.value as? String
        } ?: return null
        return try {
            val raw = Base64.decode(encoded, Base64.NO_WRAP)
            if (raw.size <= 12) return null
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, k, GCMParameterSpec(128, raw, 0, 12))
            val j = JSONObject(String(cipher.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8))
            val api = j.optString("api")
            val tok = j.optString("tok")
            if (api.isEmpty() || tok.isEmpty()) null else api to tok
        } catch (_: Exception) {
            null
        }
    }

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

    /**
     * Ключи шифрования пушей — свой для каждого сервера: чужой сервер не подделает
     * уведомление от имени другого. Хранятся как JSON {сервер: ключ}.
     * До мультиаккаунта ключ был один — в полях "key" и "server".
     */
    private fun keys(ctx: Context): MutableMap<String, String> {
        val p = prefs(ctx)
        val out = mutableMapOf<String, String>()
        val raw = p.getString("keys", null)
        if (raw != null) {
            try {
                val j = JSONObject(raw)
                for (k in j.keys()) out[k] = j.getString(k)
            } catch (_: Exception) {}
        } else {
            val k = p.getString("key", null)
            val srv = p.getString("server", null)
            if (k != null && srv != null) out[srv] = k
        }
        return out
    }

    /** Аккаунты, чьи пуши показываем: "сервер|id". "сервер|*" — старая подписка без id. */
    private fun accounts(ctx: Context): Set<String> {
        val p = prefs(ctx)
        p.getStringSet("accounts", null)?.let { return it.toSet() }
        return p.getString("server", null)?.let { setOf("$it|*") } ?: emptySet()
    }

    private fun save(ctx: Context, keys: Map<String, String>, accounts: Set<String>) {
        prefs(ctx).edit()
            .putString("keys", JSONObject(keys).toString())
            .putStringSet("accounts", accounts)
            .remove("key").remove("server")
            .apply()
    }

    /** Ключ сервера для аккаунта [user]: создаётся один раз и живёт, пока на сервере есть наш аккаунт. */
    fun key(ctx: Context, server: String, user: String): String {
        val keys = keys(ctx)
        val k = keys[server] ?: run {
            val raw = ByteArray(32).also { SecureRandom().nextBytes(it) }
            Base64.encodeToString(raw, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        }
        keys[server] = k
        val acc = accounts(ctx).filter { it != "$server|*" }.toMutableSet()
        acc += "$server|$user"
        save(ctx, keys, acc)
        return k
    }

    /** Вышли из аккаунта — его пуши больше не показываем; последний аккаунт сервера уносит и ключ. */
    @Synchronized
    fun dropAccount(ctx: Context, server: String, user: String) {
        removeConversations(ctx, "burrow/$server/$user/")
        bursts.remove("summary/$server/$user")
        val keys = keys(ctx)
        val acc = accounts(ctx).filter { it != "$server|$user" && it != "$server|*" }.toSet()
        if (acc.none { it.startsWith("$server|") }) keys.remove(server)
        save(ctx, keys, acc)
        prefs(ctx).edit().remove("media:$server|$user").apply()
        credPrefs(ctx).edit().remove("c:$server|$user").apply()
    }

    @Synchronized
    fun forget(ctx: Context) {
        removeConversations(ctx, "burrow/")
        bursts.clear()
        prefs(ctx).edit().clear().apply()
        credPrefs(ctx).edit().clear().apply()
        if (available(ctx)) {
            try {
                FirebaseMessaging.getInstance().deleteToken()
            } catch (_: Exception) {}
        }
    }

    fun onNewToken(token: String) {
        Handler(Looper.getMainLooper()).post { channel?.invokeMethod("token", token) }
    }

    fun openChat(target: Map<String, String>) {
        channel?.invokeMethod("openChat", target)
    }

    /** Цель нажатого уведомления: id чата (или жалобы), сервер и получатель (по ним выбирается аккаунт). */
    fun target(intent: Intent): Map<String, String>? {
        val server = intent.getStringExtra(EXTRA_SERVER) ?: ""
        val open = intent.getStringExtra(EXTRA_OPEN) ?: ""
        val chat = intent.getStringExtra(EXTRA_CHAT) ?: ""
        if (server.isEmpty() || (chat.isEmpty() && open != "reports" && open != "summary")) return null
        return mapOf(
            "chat" to chat,
            "server" to server,
            "to" to (intent.getStringExtra(EXTRA_TO) ?: ""),
            "open" to open,
            "report_id" to (intent.getStringExtra(EXTRA_REPORT) ?: ""),
        )
    }

    data class Payload(
        val server: String,
        val to: String,
        val chatId: String,
        val mention: Boolean,
        val chatSeq: Long = 0L,
        val messageId: String = "",
        val chatType: String = "",
        val chatTitle: String = "",
        val sender: String = "",
        val senderId: String = "",
        val avatar: String = "",
        val chatAvatar: String = "",
        val text: String = "",
        val type: String = "message",
        val reportId: String = "",
    ) {
        // В канале пишет сам канал: имя автора перед текстом не нужно, заголовок — название канала.
        val group get() = chatType == "group"
        val joinRequest get() = type == "join_request"
        val security get() = type == "security"
        val report get() = type == "report"

        /** Уведомление — своё у каждого аккаунта: один чат может быть у двух аккаунтов сервера. */
        val key get() = if (to.isEmpty()) chatId else "$server/$to/$chatId"
    }

    /** Показывать ли текст сообщения в уведомлении (настройка на устройстве). */
    fun setPreview(ctx: Context, on: Boolean) = prefs(ctx).edit().putBoolean("preview", on).apply()

    private fun preview(ctx: Context) = prefs(ctx).getBoolean("preview", true)

    /** Чат открыли в приложении — забываем накопленные строки уведомления. */
    @Synchronized
    fun clearChat(ctx: Context, chatId: String) {
        prefs(ctx).edit().remove("lines:$chatId").apply()
        // Прочитанные беседы не оставляем в меню ярлыка приложения.
        if (Build.VERSION.SDK_INT >= 30 && chatId.contains('/')) {
            shortcutWorker.execute {
                runCatching {
                    val manager = ctx.getSystemService(ShortcutManager::class.java) ?: return@runCatching
                    val id = "burrow/$chatId"
                    if (manager.dynamicShortcuts.any { it.id == id }) manager.removeDynamicShortcuts(listOf(id))
                }
            }
        }
        val iterator = bursts.iterator()
        while (iterator.hasNext()) {
            val (key, burst) = iterator.next()
            if (burst.titles.remove(chatId) != null && burst.titles.isEmpty()) {
                iterator.remove()
                if (burst.count >= 3) {
                    val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.cancel(notificationId(key))
                }
            }
        }
    }

    private fun decrypt(key: String, raw: ByteArray): JSONObject? = try {
        val k = Base64.decode(key, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(k, "AES"), GCMParameterSpec(128, raw, 0, 12))
        c.updateAAD(AAD.toByteArray())
        JSONObject(String(c.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8))
    } catch (e: Exception) {
        null
    }

    fun decode(ctx: Context, data: Map<String, String>): Payload? {
        val enc = data["enc"] ?: return null // без шифра не принимаем
        val raw = try {
            Base64.decode(enc, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        } catch (e: Exception) {
            return null
        }
        if (raw.size < 13) return null
        // Подходит ключ того сервера, от имени которого пуш: ключом одного сервера
        // нельзя подписать пуш «от» другого.
        var json: JSONObject? = null
        var server = ""
        for ((srv, key) in keys(ctx)) {
            val j = decrypt(key, raw) ?: continue
            if (j.optString("server") == srv) {
                json = j
                server = srv
                break
            }
        }
        if (json == null) return null // вышли из аккаунта или чужой пуш
        fun rawStr(k: String) = (json.opt(k) as? String) ?: ""
        fun str(k: String, max: Int) = rawStr(k).replace(Regex("[\\u0000-\\u001F\\u007F\\u200B-\\u200F\\u202A-\\u202E\\u2060-\\u2069\\uFEFF]"), " ").trim().take(max)
        val acc = accounts(ctx)
        val to = str("to", 64)
        val known = if (to.isNotEmpty()) "$server|$to" in acc || "$server|*" in acc
        else acc.any { it.startsWith("$server|") }
        if (!known) return null // аккаунт с этого устройства уже вышел
        val type = rawStr("type").ifEmpty { "message" }
        val chat = str("chat_id", 64)
        // У тревоги и жалобы чата нет.
        if (chat.isEmpty() && type != "security" && type != "report") return null
        val reportId = str("report_id", 64).let {
            if (Regex("^[0-9a-fA-F-]{8,64}$").matches(it)) it else ""
        }
        return Payload(
            server = server,
            to = to,
            chatId = chat,
            mention = json.optBoolean("mention"),
            chatSeq = json.optLong("chat_seq", 0L),
            messageId = str("message_id", 64),
            chatType = str("chat_type", 16),
            chatTitle = str("chat_title", 128),
            sender = str("sender", 64),
            senderId = str("sender_id", 64),
            avatar = str("avatar", 64),
            chatAvatar = str("chat_avatar", 64),
            text = str("text", 200),
            type = type.take(32),
            reportId = reportId,
        )
    }

    /** Читаем только кеш получателя. На старых версиях файлы лежали рядом с вложениями. */
    private fun cachedAvatar(ctx: Context, p: Payload, mediaId: String): Bitmap? {
        if (!Regex("^[A-Za-z0-9_-]{8,64}$").matches(mediaId)) return null
        val folder = prefs(ctx).getString("media:${p.server}|${p.to}", null) ?: return null
        val root = File(ctx.filesDir, "media/$folder")
        val f = File(root, "avatars/$mediaId").takeIf { it.isFile } ?: File(root, mediaId)
        return avatarFile(f)
    }

    private fun avatarFile(f: File): Bitmap? {
        if (!f.isFile) return null
        return try {
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(f.path, opts)
            opts.inJustDecodeBounds = false
            opts.inSampleSize = 1
            while (maxOf(opts.outWidth, opts.outHeight) / opts.inSampleSize > 512) opts.inSampleSize *= 2
            BitmapFactory.decodeFile(f.path, opts)?.let(::circle)
        } catch (_: Throwable) {
            null
        }
    }

    // Android 11+ берёт значок беседы из долгоживущего ярлыка. Обычный
    // largeIcon многие оболочки показывают справа, как вложенную картинку.
    private val shortcutWorker = Executors.newSingleThreadExecutor()

    fun localConversation(ctx: Context, key: String, title: String, path: String, result: MethodChannel.Result) {
        shortcutWorker.execute {
            val id = runCatching {
                if (Build.VERSION.SDK_INT < 30) return@runCatching null
                val f = File(path)
                val avatar = avatarFile(f) ?: return@runCatching null
                conversation(ctx, key, title, avatar, f.name + ":" + f.lastModified())
            }.getOrNull()
            Handler(Looper.getMainLooper()).post { result.success(id) }
        }
    }

    private fun removeConversations(ctx: Context, prefix: String) {
        if (Build.VERSION.SDK_INT < 30) return
        shortcutWorker.execute {
            runCatching {
                val manager = ctx.getSystemService(ShortcutManager::class.java) ?: return@runCatching
                val flags = ShortcutManager.FLAG_MATCH_DYNAMIC or ShortcutManager.FLAG_MATCH_CACHED
                val ids = manager.getShortcuts(flags).map { it.id }.filter { it.startsWith(prefix) }
                if (ids.isNotEmpty()) {
                    manager.removeDynamicShortcuts(ids)
                    manager.removeLongLivedShortcuts(ids)
                }
            }
        }
    }

    private fun conversation(ctx: Context, key: String, title: String, avatar: Bitmap, version: String): String? {
        if (Build.VERSION.SDK_INT < 30 || title.isBlank()) return null
        val parts = key.split('/', limit = 3)
        if (parts.size != 3 || parts.any { it.isBlank() }) return null
        val (server, user, chat) = parts
        val id = "burrow/$key"
        return try {
            val manager = ctx.getSystemService(ShortcutManager::class.java) ?: return null
            // Не перезаписываем изображение при каждом сообщении.
            val current = manager.dynamicShortcuts.firstOrNull { it.id == id }
            if (current != null && current.shortLabel == title && current.extras?.getString("avatar") == version) return id
            val open = Intent(ctx, MainActivity::class.java).setAction(Intent.ACTION_VIEW)
                .putExtra(EXTRA_CHAT, chat).putExtra(EXTRA_SERVER, server).putExtra(EXTRA_TO, user)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val icon = Icon.createWithBitmap(avatar)
            val person = android.app.Person.Builder().setKey(id).setName(title).setIcon(icon).build()
            val shortcut = ShortcutInfo.Builder(ctx, id)
                .setShortLabel(title).setIcon(icon).setIntent(open)
                .setPerson(person).setLongLived(true)
                .setExtras(PersistableBundle().apply { putString("avatar", version) })
            manager.pushDynamicShortcut(shortcut.build())
            id.takeIf { manager.dynamicShortcuts.any { item -> item.id == id } }
        } catch (_: RuntimeException) {
            // Лимит ярлыков или заблокированное устройство не должны прервать доставку.
            null
        }
    }

    private fun circle(src: Bitmap): Bitmap {
        val side = minOf(src.width, src.height, 256)
        val out = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        c.drawCircle(side / 2f, side / 2f, side / 2f, p)
        p.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        val s = minOf(src.width, src.height)
        val from = Rect((src.width - s) / 2, (src.height - s) / 2, (src.width + s) / 2, (src.height + s) / 2)
        c.drawBitmap(src, from, Rect(0, 0, side, side), p)
        return out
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

    /**
     * Заявка на вступление (админам чата): отдельный канал и своё уведомление на чат,
     * не в стопке сообщений. Нажатие открывает список заявок (Dart: open=requests).
     */
    private fun showJoinRequest(ctx: Context, nm: NotificationManager, p: Payload) {
        val channelId = "requests"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) {
            nm.createNotificationChannel(
                NotificationChannel(channelId, "Заявки на вступление", NotificationManager.IMPORTANCE_HIGH),
            )
        }
        // Тот же ключ, что в Dart (Notifications.requestsKey).
        val id = notificationId("${p.key}/requests")
        val open = Intent(ctx, MainActivity::class.java)
            .putExtra(EXTRA_CHAT, p.chatId)
            .putExtra(EXTRA_SERVER, p.server)
            .putExtra(EXTRA_TO, p.to)
            .putExtra(EXTRA_OPEN, "requests")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pi = PendingIntent.getActivity(
            ctx, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // Без превью сервер не присылает ни названия, ни имени.
        val title = if (p.chatTitle.isNotEmpty()) "Новая заявка в «${p.chatTitle}»" else "Новая заявка на вступление"
        val text = if (p.sender.isNotEmpty()) "${p.sender} хочет вступить" else "Откройте, чтобы одобрить или отклонить"
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channelId) else Notification.Builder(ctx)
        b.setSmallIcon(R.drawable.ic_stat_burrow)
            .setColor(0xFFFF8A3D.toInt())
            .setContentTitle(title)
            .setContentText(text)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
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

    /**
     * Тревога о безопасности аккаунта (кто-то ввёл пароль без кода 2FA, администратор
     * выключил защиту): свой канал, одно уведомление на аккаунт. Нажатие открывает приложение.
     */
    private fun showSecurity(ctx: Context, nm: NotificationManager, p: Payload) {
        val channelId = "security"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) {
            nm.createNotificationChannel(
                NotificationChannel(channelId, "Безопасность аккаунта", NotificationManager.IMPORTANCE_HIGH),
            )
        }
        // Тот же ключ, что в Dart (Notifications.securityKey).
        val id = notificationId("security/${p.server}/${p.to}")
        val open = Intent(ctx, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pi = PendingIntent.getActivity(
            ctx, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val text = p.text.ifEmpty { "Проверьте безопасность аккаунта" }
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channelId) else Notification.Builder(ctx)
        b.setSmallIcon(R.drawable.ic_stat_burrow)
            .setColor(0xFFFF8A3D.toInt())
            .setContentTitle("Безопасность аккаунта")
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .setCategory(Notification.CATEGORY_STATUS)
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

    /**
     * Новая жалоба (администраторам сервера): отдельный канал, нажатие открывает карточку жалобы.
     */
    private fun showReport(ctx: Context, nm: NotificationManager, p: Payload) {
        val channelId = "reports"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) {
            nm.createNotificationChannel(
                NotificationChannel(channelId, "Жалобы и модерация", NotificationManager.IMPORTANCE_HIGH),
            )
        }
        val id = notificationId("report/${p.server}/${p.to}/${p.reportId.ifEmpty { "all" }}")
        val open = Intent(ctx, MainActivity::class.java)
            .putExtra(EXTRA_SERVER, p.server)
            .putExtra(EXTRA_TO, p.to)
            .putExtra(EXTRA_OPEN, "reports")
            .apply { if (p.reportId.isNotEmpty()) putExtra(EXTRA_REPORT, p.reportId) }
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pi = PendingIntent.getActivity(
            ctx, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val showText = preview(ctx)
        val title = if (showText && p.chatTitle.isNotEmpty()) p.chatTitle else "Новая жалоба"
        val text = if (showText && p.text.isNotEmpty()) p.text else "Откройте раздел жалоб для проверки"
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channelId) else Notification.Builder(ctx)
        b.setSmallIcon(R.drawable.ic_stat_burrow)
            .setColor(0xFFFF8A3D.toInt())
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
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

    private class Burst {
        val titles = linkedMapOf<String, String>()
        var last = 0L
        var count = 0
    }

    private val bursts = mutableMapOf<String, Burst>()

    // Повторяем правило UnifiedPush. Не откладываем показ таймером:
    // после возврата onMessageReceived Android вправе выгрузить процесс.
    @Synchronized
    private fun showBurst(ctx: Context, nm: NotificationManager, p: Payload, title: String, channelId: String): Boolean {
        if (p.to.isEmpty()) return false
        val key = "summary/${p.server}/${p.to}"
        val now = SystemClock.elapsedRealtime()
        val burst = bursts[key]?.takeIf { now - it.last <= 4000 } ?: Burst().also { bursts[key] = it }
        burst.last = now
        burst.count++
        val changed = burst.titles.put(p.key, title) == null
        if (burst.count < 3) return false
        if (burst.count > 3 && (!changed || burst.titles.size > 4)) return true

        val id = notificationId(key)
        val open = Intent(ctx, MainActivity::class.java)
            .putExtra(EXTRA_SERVER, p.server)
            .putExtra(EXTRA_TO, p.to)
            .putExtra(EXTRA_OPEN, "summary")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pi = PendingIntent.getActivity(ctx, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val body = burst.titles.values.joinToString(limit = 3, truncated = "и другие")
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channelId) else Notification.Builder(ctx)
        b.setSmallIcon(R.drawable.ic_stat_burrow)
            .setContentTitle("Новые сообщения")
            .setContentText(body)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(pi)
            .setAutoCancel(true)
        try {
            nm.notify(id, b.build())
            if (burst.count == 3) {
                burst.titles.keys.forEach { nm.cancel(notificationId(it)) }
            }
        } catch (_: SecurityException) {
            // Пользователь не дал разрешение на уведомления.
        }
        return true
    }

    fun show(ctx: Context, p: Payload) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (p.type == "read") {
            clearChat(ctx, p.key)
            nm.cancel(notificationId(p.key))
            return
        }
        if (p.security) return showSecurity(ctx, nm, p)
        if (p.report) return showReport(ctx, nm, p)
        if (p.joinRequest) return showJoinRequest(ctx, nm, p)
        if (p.type != "message") return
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
        // Старый сервер не присылает имён — тогда как раньше: «Burrow / Новое сообщение».
        val showText = preview(ctx) && p.text.isNotEmpty()
        val line = when {
            showText -> p.text
            p.mention -> "Вас упомянули"
            else -> "Новое сообщение"
        }
        val title = when {
            p.group && p.chatTitle.isNotEmpty() -> p.chatTitle
            p.sender.isNotEmpty() -> p.sender
            else -> "Burrow"
        }
        if (showBurst(ctx, nm, p, title, channelId)) return
        val id = notificationId(p.key)
        val open = Intent(ctx, MainActivity::class.java)
            .putExtra(EXTRA_CHAT, p.chatId)
            .putExtra(EXTRA_SERVER, p.server)
            .putExtra(EXTRA_TO, p.to)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pi = PendingIntent.getActivity(
            ctx, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channelId) else Notification.Builder(ctx)
        val senderAvatar = cachedAvatar(ctx, p, p.avatar)
        val groupAvatar = if (p.group) cachedAvatar(ctx, p, p.chatAvatar) else null
        val avatar = groupAvatar ?: senderAvatar
        val shortcut = if (avatar != null && p.sender.isNotEmpty()) {
            conversation(ctx, p.key, title, avatar, if (groupAvatar != null) p.chatAvatar else p.avatar)
        } else null
        // Несколько сообщений подряд — стопкой, как в Telegram (последние 6).
        val lines = rememberLine(ctx, nm, id, p.key, p.sender, line)
        if (Build.VERSION.SDK_INT >= 28 && p.sender.isNotEmpty()) {
            val me = android.app.Person.Builder().setName("Вы").build()
            val style = Notification.MessagingStyle(me)
            if (p.group) {
                style.setConversationTitle(p.chatTitle)
                style.setGroupConversation(true)
            }
            for (i in 0 until lines.length()) {
                val o = lines.getJSONObject(i)
                val pb = android.app.Person.Builder().setName(o.optString("from").ifEmpty { title })
                if (i == lines.length() - 1 && senderAvatar != null) pb.setIcon(Icon.createWithBitmap(senderAvatar))
                style.addMessage(o.optString("text"), o.optLong("at"), pb.build())
            }
            b.setStyle(style)
        } else {
            val text = if (p.group && p.sender.isNotEmpty() && showText) "${p.sender}: $line" else line
            b.setContentText(text)
            if (lines.length() > 1) {
                val inbox = Notification.InboxStyle()
                for (i in 0 until lines.length()) {
                    val o = lines.getJSONObject(i)
                    val from = o.optString("from")
                    inbox.addLine(if (p.group && from.isNotEmpty()) "$from: ${o.optString("text")}" else o.optString("text"))
                }
                b.setStyle(inbox)
            }
        }
        if (shortcut != null && Build.VERSION.SDK_INT >= 30) {
            b.setShortcutId(shortcut)
        } else if (avatar != null) {
            b.setLargeIcon(avatar)
        }
        b.setSmallIcon(R.drawable.ic_stat_burrow)
            .setColor(0xFFFF8A3D.toInt())
            .setContentTitle(title)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(pi)
        if (Build.VERSION.SDK_INT >= 24) {
            val readIntent = Intent(ctx, NotificationActionReceiver::class.java)
                .setAction(NotificationActionReceiver.ACTION_MARK_READ)
                .putExtra(EXTRA_CHAT, p.chatId)
                .putExtra(EXTRA_SERVER, p.server)
                .putExtra(EXTRA_TO, p.to)
                .putExtra(NotificationActionReceiver.EXTRA_CHAT_SEQ, p.chatSeq)
            val readPi = PendingIntent.getBroadcast(
                ctx,
                id xor 0x10001,
                readIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            @Suppress("DEPRECATION")
            b.addAction(Notification.Action.Builder(0, "Прочитано", readPi).build())

            if (p.chatType != "channel") {
                val replyIntent = Intent(ctx, NotificationActionReceiver::class.java)
                    .setAction(NotificationActionReceiver.ACTION_REPLY)
                    .putExtra(EXTRA_CHAT, p.chatId)
                    .putExtra(EXTRA_SERVER, p.server)
                    .putExtra(EXTRA_TO, p.to)
                    .putExtra(NotificationActionReceiver.EXTRA_CHAT_SEQ, p.chatSeq)
                val mutableFlag = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                val replyPi = PendingIntent.getBroadcast(
                    ctx,
                    id xor 0x20002,
                    replyIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag,
                )
                val remoteInput = RemoteInput.Builder(NotificationActionReceiver.KEY_REMOTE_REPLY)
                    .setLabel("Ответить…")
                    .build()
                @Suppress("DEPRECATION")
                b.addAction(Notification.Action.Builder(0, "Ответить", replyPi).addRemoteInput(remoteInput).build())
            }
        }
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < 26) b.setPriority(Notification.PRIORITY_HIGH)
        try {
            nm.notify(id, b.build())
        } catch (_: SecurityException) {
            // Уведомления запрещены пользователем.
        }
    }

    /**
     * Строки уведомления чата: продолжаем стопку, только пока уведомление висит.
     * Смахнули или открыли чат — начинаем заново.
     */
    private fun rememberLine(ctx: Context, nm: NotificationManager, id: Int, chatId: String, from: String, text: String): JSONArray {
        val p = prefs(ctx)
        val active = Build.VERSION.SDK_INT >= 23 && nm.activeNotifications.any { it.id == id }
        val old = if (active) try {
            JSONArray(p.getString("lines:$chatId", "[]"))
        } catch (_: Exception) {
            JSONArray()
        } else JSONArray()
        old.put(JSONObject().put("from", from).put("text", text).put("at", System.currentTimeMillis()))
        val out = JSONArray()
        for (i in maxOf(0, old.length() - 6) until old.length()) out.put(old.get(i))
        p.edit().putString("lines:$chatId", out.toString()).apply()
        return out
    }
}
