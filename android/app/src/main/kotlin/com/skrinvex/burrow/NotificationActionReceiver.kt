package com.skrinvex.burrow

import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.Executors
import org.json.JSONObject

/**
 * Фоновая обработка кнопок «Прочитано» и «Ответить» из уведомления Android:
 * срабатывает даже когда приложение полностью выгружено из памяти.
 */
class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != ACTION_MARK_READ && action != ACTION_REPLY) return

        val chatId = intent.getStringExtra(PushBridge.EXTRA_CHAT) ?: return
        if (!CHAT_ID_RE.matches(chatId)) return
        val server = intent.getStringExtra(PushBridge.EXTRA_SERVER) ?: ""
        val to = intent.getStringExtra(PushBridge.EXTRA_TO) ?: ""
        val chatSeq = intent.getLongExtra(EXTRA_CHAT_SEQ, 0L)

        val replyText = if (action == ACTION_REPLY) {
            RemoteInput.getResultsFromIntent(intent)
                ?.getCharSequence(KEY_REMOTE_REPLY)
                ?.toString()
                ?.trim()
                .orEmpty()
        } else {
            ""
        }
        if (action == ACTION_REPLY && replyText.isEmpty()) return

        val pending = goAsync()
        val appCtx = context.applicationContext
        val clientHeader = clientHeaderValue(appCtx)
        executor.execute {
            try {
                val creds = PushBridge.getAccountCreds(appCtx, server, to) ?: return@execute
                val apiBase = creds.first.trimEnd('/')
                val token = creds.second
                if (!apiBase.startsWith("https://") && !apiBase.startsWith("http://")) return@execute
                val key = PushBridge.keyFor(chatId, server, to)

                if (action == ACTION_MARK_READ) {
                    val ok = if (chatSeq > 0) {
                        postJson(apiBase, token, clientHeader, "/chats/$chatId/read", JSONObject().put("up_to", chatSeq))
                    } else {
                        true
                    }
                    if (ok) PushBridge.cancelChatNotification(appCtx, key)
                } else {
                    val body = JSONObject()
                        .put("client_msg_id", UUID.randomUUID().toString())
                        .put("content", JSONObject().put("type", "text").put("text", replyText))
                    if (postJson(apiBase, token, clientHeader, "/chats/$chatId/messages", body)) {
                        if (chatSeq > 0) {
                            postJson(apiBase, token, clientHeader, "/chats/$chatId/read", JSONObject().put("up_to", chatSeq))
                        }
                        PushBridge.cancelChatNotification(appCtx, key)
                    }
                }
            } catch (_: Exception) {
                // Сетевая ошибка в фоне — уведомление оставляем, чтобы пользователь не потерял чат.
            } finally {
                pending.finish()
            }
        }
    }

    private fun clientHeaderValue(context: Context): String {
        val raw = try {
            val info = if (Build.VERSION.SDK_INT >= 33) {
                context.packageManager.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
            info.versionName?.substringBefore('+')?.trim().orEmpty()
        } catch (_: Exception) {
            ""
        }
        val ver = if (SEMVER_RE.matches(raw)) raw else "dev"
        return "android/$ver"
    }

    private fun postJson(
        apiBase: String,
        token: String,
        clientHeader: String,
        path: String,
        payload: JSONObject,
    ): Boolean {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL("$apiBase$path").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                instanceFollowRedirects = false
                connectTimeout = 4_000
                readTimeout = 4_000
                doOutput = true
                setRequestProperty("Authorization", "Bearer $token")
                setRequestProperty("X-Burrow-Client", clientHeader)
                setRequestProperty("Content-Type", "application/json; charset=utf-8")
            }
            val bytes = payload.toString().toByteArray(Charsets.UTF_8)
            conn.outputStream.use { it.write(bytes) }
            conn.responseCode in 200..299
        } finally {
            conn?.disconnect()
        }
    }

    companion object {
        const val ACTION_MARK_READ = "com.skrinvex.burrow.ACTION_MARK_READ"
        const val ACTION_REPLY = "com.skrinvex.burrow.ACTION_REPLY"
        const val EXTRA_CHAT_SEQ = "burrow_chat_seq"
        const val KEY_REMOTE_REPLY = "reply_text"

        private val CHAT_ID_RE = Regex("^[0-9a-fA-F-]{8,64}$")
        private val SEMVER_RE = Regex("^\\d+\\.\\d+\\.\\d+$")
        private val executor = Executors.newCachedThreadPool()
    }
}
