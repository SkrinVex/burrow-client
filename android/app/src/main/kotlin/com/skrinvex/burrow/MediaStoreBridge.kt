package com.skrinvex.burrow

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Сохранение фото, видео и файлов в общие коллекции Android через MediaStore (`burrow/media_store`).
 */
object MediaStoreBridge {
    const val CHANNEL = "burrow/media_store"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun attach(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "saveToMediaStore" -> {
                    val args = call.arguments as? Map<*, *>
                    val sourcePath = (args?.get("sourcePath") as? String)?.trim().orEmpty()
                    val fileName = (args?.get("fileName") as? String).orEmpty()
                    val mimeType = (args?.get("mimeType") as? String)?.trim().orEmpty()
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    if (sourcePath.isEmpty()) {
                        result.error("invalid_source", "Путь к файлу не задан", null)
                        return@setMethodCallHandler
                    }
                    saveFile(app, sourcePath, fileName, mimeType, result)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun isInsideRoot(file: File, root: File): Boolean {
        val prefix = root.path.trimEnd(File.separatorChar) + File.separatorChar
        return file.path.startsWith(prefix)
    }

    private fun sanitizeName(raw: String): String {
        val cleaned = raw
            .replace(Regex("[/\\\\\\x00-\\x1F\\x7F]"), "_")
            .trim()
            .dropWhile { it == '.' }
        return cleaned.ifEmpty { "file" }
    }

    private fun saveFile(
        context: Context,
        sourcePath: String,
        fileName: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        executor.execute {
            try {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    mainHandler.post { result.success(null) }
                    return@execute
                }
                val src = File(sourcePath).canonicalFile
                val cacheRoot = context.cacheDir.canonicalFile
                val filesRoot = context.filesDir.canonicalFile
                if (!src.isFile || (!isInsideRoot(src, cacheRoot) && !isInsideRoot(src, filesRoot))) {
                    mainHandler.post { result.error("invalid_source", "Файл недоступен для сохранения", null) }
                    return@execute
                }

                val cleanName = sanitizeName(fileName)
                val lowerMime = mimeType.lowercase()
                val (collection, relPath) = when {
                    lowerMime.startsWith("image/") && !lowerMime.startsWith("image/svg") ->
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI to "${Environment.DIRECTORY_PICTURES}/Burrow"
                    lowerMime.startsWith("video/") ->
                        MediaStore.Video.Media.EXTERNAL_CONTENT_URI to "${Environment.DIRECTORY_MOVIES}/Burrow"
                    else ->
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI to "${Environment.DIRECTORY_DOWNLOADS}/Burrow"
                }

                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, cleanName)
                    if (mimeType.isNotEmpty()) put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relPath)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }

                val resolver = context.contentResolver
                val uri: Uri = resolver.insert(collection, values)
                    ?: throw IllegalStateException("Не удалось создать запись MediaStore")
                try {
                    val out = resolver.openOutputStream(uri)
                        ?: throw IllegalStateException("Не удалось открыть поток MediaStore")
                    out.use { dst ->
                        src.inputStream().use { input -> input.copyTo(dst) }
                    }
                    values.clear()
                    values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                    resolver.update(uri, values, null, null)
                    mainHandler.post { result.success(uri.toString()) }
                } catch (e: Exception) {
                    try {
                        resolver.delete(uri, null, null)
                    } catch (_: Exception) {}
                    throw e
                }
            } catch (e: Exception) {
                mainHandler.post { result.error("save_failed", e.message ?: "Не удалось сохранить файл", null) }
            }
        }
    }
}
