package com.skrinvex.burrow

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import androidx.core.content.FileProvider

class ClipboardFileProvider : FileProvider()

/**
 * Чтение изображений и файлов из системного буфера обмена и URI клавиатуры (IME).
 * Для проверки наличия медиа используется только primaryClipDescription, чтобы не вызывать
 * лишнее системное уведомление «приложение получило доступ к буферу» на Android 12+.
 */
object ClipboardBridge {
    private const val CHANNEL = "burrow/clipboard"
    private const val MAX_ITEMS = 10
    private const val MAX_COPY_BYTES = 512L * 1024L * 1024L
    private const val STALE_AGE_MS = 24L * 60L * 60L * 1000L

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun attach(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "writeImage" -> writeImage(app, call.argument<String>("path"), call.argument<String>("mime"), result)
                "hasMedia" -> result.success(hasMedia(app))
                "read" -> read(app, result)
                "readUri" -> {
                    val uri = call.argument<String>("uri")
                    val mime = call.argument<String>("mime")
                    readUri(app, uri, mime, result)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun writeImage(ctx: Context, path: String?, mime: String?, result: MethodChannel.Result) {
        val ext = when (mime?.lowercase()) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            "image/bmp", "image/x-ms-bmp" -> "bmp"
            "image/x-icon", "image/vnd.microsoft.icon" -> "ico"
            else -> null
        }
        if (path == null || ext == null) {
            result.success(false)
            return
        }
        executor.execute {
            val uri = runCatching {
                val source = File(path).canonicalFile
                require(source.isFile && source.length() in 1L..MAX_COPY_BYTES)
                val dir = File(ctx.cacheDir, "clipboard-images").apply { mkdirs() }
                val cutoff = System.currentTimeMillis() - STALE_AGE_MS
                dir.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
                val copy = File.createTempFile("photo-", ".$ext", dir)
                source.copyTo(copy, overwrite = true)
                FileProvider.getUriForFile(ctx, "${ctx.packageName}.clipboard", copy)
            }.getOrNull()
            mainHandler.post {
                val copied = uri != null && runCatching {
                    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    cm.setPrimaryClip(ClipData.newUri(ctx.contentResolver, "Фото", uri))
                }.isSuccess
                result.success(copied)
            }
        }
    }

    private fun hasMedia(ctx: Context): Boolean {
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
        val desc = cm.primaryClipDescription ?: return false
        for (i in 0 until desc.mimeTypeCount) {
            val mime = desc.getMimeType(i).lowercase()
            if (isMediaMime(mime)) return true
        }
        return false
    }

    private fun isMediaMime(mime: String): Boolean =
        mime.startsWith("image/") ||
            mime.startsWith("video/") ||
            mime.startsWith("audio/") ||
            mime.startsWith("application/") ||
            mime == "text/uri-list"

    private fun read(ctx: Context, result: MethodChannel.Result) {
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        if (cm == null || !cm.hasPrimaryClip()) {
            result.success(null)
            return
        }
        val clip: ClipData = try {
            cm.primaryClip
        } catch (_: SecurityException) {
            null
        } ?: run {
            result.success(null)
            return
        }

        val fallbackMime = findFallbackMime(clip)
        val uris = ArrayList<Uri>(MAX_ITEMS)
        val count = minOf(clip.itemCount, MAX_ITEMS)
        for (i in 0 until count) {
            val uri = clip.getItemAt(i).uri
            if (uri != null) uris.add(uri)
        }
        if (uris.isEmpty()) {
            result.success(null)
            return
        }

        executor.execute {
            pruneOldCache(ctx)
            val items = ArrayList<Map<String, Any?>>(uris.size)
            for (uri in uris) {
                val copied = copyUri(ctx, uri, fallbackMime)
                if (copied != null) items.add(copied)
            }
            mainHandler.post {
                if (items.isEmpty()) {
                    result.success(null)
                } else {
                    result.success(mapOf("kind" to "files", "items" to items, "skippedDirs" to 0))
                }
            }
        }
    }

    private fun readUri(ctx: Context, uriStr: String?, mimeHint: String?, result: MethodChannel.Result) {
        if (uriStr.isNullOrEmpty()) {
            result.success(null)
            return
        }
        val uri = try {
            Uri.parse(uriStr)
        } catch (_: Exception) {
            result.success(null)
            return
        }
        executor.execute {
            pruneOldCache(ctx)
            val copied = copyUri(ctx, uri, mimeHint)
            mainHandler.post { result.success(copied) }
        }
    }

    private fun findFallbackMime(clip: ClipData): String? {
        val desc = clip.description
        for (i in 0 until desc.mimeTypeCount) {
            val mime = desc.getMimeType(i)
            if (mime != null && !mime.startsWith("text/vnd.")) return mime
        }
        return null
    }

    private fun copyUri(ctx: Context, uri: Uri, mimeHint: String?): Map<String, Any?>? {
        val resolver = ctx.contentResolver
        val resolvedMime = try {
            resolver.getType(uri)
        } catch (_: Exception) {
            null
        } ?: mimeHint

        var name = queryDisplayName(ctx, uri) ?: uri.lastPathSegment
        name = sanitizeName(name, resolvedMime)

        val dir = File(ctx.cacheDir, "clipboard").apply { mkdirs() }
        val out = File(dir, "cb_${System.nanoTime()}_$name")
        return try {
            val opened = resolver.openInputStream(uri) ?: return null
            var total = 0L
            opened.use { input ->
                out.outputStream().use { output ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buf)
                        if (read < 0) break
                        total += read
                        if (total > MAX_COPY_BYTES) {
                            out.delete()
                            return null
                        }
                        output.write(buf, 0, read)
                    }
                }
            }
            if (total <= 0L) {
                out.delete()
                return null
            }
            mapOf(
                "path" to out.absolutePath,
                "name" to name,
                "mime" to resolvedMime,
                "temporary" to true,
            )
        } catch (_: Exception) {
            out.delete()
            null
        }
    }

    private fun queryDisplayName(ctx: Context, uri: Uri): String? {
        return try {
            ctx.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun sanitizeName(raw: String?, mime: String?): String {
        val cleaned = (raw ?: "")
            .replace(Regex("[\\x00-\\x1F\\\\/:*?\"<>|]"), "_")
            .trim()
            .trimStart('.')
            .take(120)
        if (cleaned.isNotEmpty() && cleaned.contains('.')) return cleaned
        val base = if (cleaned.isNotEmpty()) cleaned else "pasted_${System.currentTimeMillis()}"
        val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it.lowercase()) }
        return if (!ext.isNullOrEmpty()) "$base.$ext" else base
    }

    private fun pruneOldCache(ctx: Context) {
        val dir = File(ctx.cacheDir, "clipboard")
        val files = dir.listFiles() ?: return
        val cutoff = System.currentTimeMillis() - STALE_AGE_MS
        for (f in files) {
            if (f.isFile && f.lastModified() < cutoff) f.delete()
        }
    }
}
