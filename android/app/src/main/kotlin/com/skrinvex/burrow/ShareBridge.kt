package com.skrinvex.burrow

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Приём файлов и текста от других приложений через ACTION_SEND и ACTION_SEND_MULTIPLE (`burrow/share`).
 */
object ShareBridge {
    const val CHANNEL = "burrow/share"
    private const val MAX_FILES = 10
    private const val MAX_FILE_BYTES = 256L * 1024 * 1024

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    // All queue access is on the main thread. The Dart isolate can outlive
    // an Activity, so notifications are hints and only takeInitial consumes.
    private val pending = ArrayDeque<Map<String, Any>>()

    fun attach(engine: FlutterEngine): MethodChannel {
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeInitial" -> result.success(pending.pollFirst())
                else -> result.notImplemented()
            }
        }
        if (pending.isNotEmpty()) ch.invokeMethod("shareAvailable", null)
        return ch
    }

    fun detach(binding: MethodChannel?) {
        if (binding !== channel) return
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun handleIntent(context: Context, intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim().orEmpty()
        val uris = mutableListOf<Uri>()

        if (action == Intent.ACTION_SEND) {
            extractStreamUri(intent)?.let { uris.add(it) }
        } else {
            extractStreamUris(intent)?.let { uris.addAll(it) }
        }

        if (uris.isEmpty()) {
            intent.clipData?.let { clip ->
                for (i in 0 until minOf(clip.itemCount, MAX_FILES)) {
                    clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            }
        }
        if (uris.isEmpty()) {
            if (text.isEmpty()) return
            deliverPayload(mapOf("paths" to emptyList<String>(), "text" to text, "subject" to subject))
            return
        }

        val appCtx = context.applicationContext
        val targets = uris.take(MAX_FILES)
        executor.execute {
            val dir = File(appCtx.cacheDir, "shared").apply { mkdirs() }
            val paths = mutableListOf<String>()
            for (uri in targets) {
                copyUriToCache(appCtx, uri, dir)?.let { paths.add(it.absolutePath) }
            }
            if (paths.isEmpty() && text.isEmpty()) return@execute
            val payload = mapOf<String, Any>(
                "paths" to paths,
                "text" to text,
                "subject" to subject,
            )
            mainHandler.post { deliverPayload(payload) }
        }
    }

    private fun deliverPayload(payload: Map<String, Any>) {
        pending.addLast(payload)
        channel?.invokeMethod("shareAvailable", null)
    }

    @Suppress("DEPRECATION")
    private fun extractStreamUri(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }

    @Suppress("DEPRECATION")
    private fun extractStreamUris(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
        }

    private fun copyUriToCache(context: Context, uri: Uri, dir: File): File? {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return null
        return try {
            val resolver = context.contentResolver
            var displayName = ""
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) displayName = c.getString(idx).orEmpty()
                }
            }
            if (displayName.isEmpty()) {
                displayName = uri.lastPathSegment?.substringAfterLast('/') ?: "file"
            }
            val rawSafe = displayName.replace(Regex("[^A-Za-z0-9_.а-яА-ЯёЁ-]"), "_")
            val dot = rawSafe.lastIndexOf('.')
            val safe = if (dot > 0 && rawSafe.length - dot <= 16) {
                val ext = rawSafe.substring(dot)
                val stem = rawSafe.substring(0, dot).take((80 - ext.length).coerceAtLeast(1))
                "$stem$ext"
            } else {
                rawSafe.take(80)
            }.ifEmpty { "file" }
            val unique = UUID.randomUUID().toString().take(8)
            val dst = File(dir, "${System.currentTimeMillis()}-$unique-$safe")
            var total = 0L
            var exceeded = false
            resolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dst).use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > MAX_FILE_BYTES) {
                            exceeded = true
                            break
                        }
                        out.write(buf, 0, n)
                    }
                }
            } ?: return null
            if (exceeded || dst.length() == 0L) {
                dst.delete()
                return null
            }
            dst
        } catch (_: Exception) {
            null
        }
    }
}
