package com.skrinvex.burrow

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Извлечение размеров, длительности и JPEG-миниатюры локального видео на Android (`burrow/media_meta`).
 */
object MediaMetaBridge {
    const val CHANNEL = "burrow/media_meta"
    private const val MAX_DIM = 640
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun attach(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "videoMeta" -> {
                    val path = call.argument<String>("path")?.trim().orEmpty()
                    if (path.isEmpty()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    extractVideoMeta(app, path, result)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun extractVideoMeta(context: Context, path: String, result: MethodChannel.Result) {
        executor.execute {
            val ret = MediaMetadataRetriever()
            var frame: Bitmap? = null
            var scaled: Bitmap? = null
            try {
                ret.setDataSource(path)
                val durMs = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                val rawW = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                val rawH = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                val rot = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                val width = if (rot == 90 || rot == 270) rawH else rawW
                val height = if (rot == 90 || rot == 270) rawW else rawH

                frame = ret.getFrameAtTime(500_000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: ret.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                var thumbPath: String? = null
                if (frame != null) {
                    val longest = max(frame.width, frame.height)
                    val outBmp = if (longest > MAX_DIM && longest > 0) {
                        val scale = MAX_DIM.toFloat() / longest.toFloat()
                        val tw = max(1, (frame.width * scale).roundToInt())
                        val th = max(1, (frame.height * scale).roundToInt())
                        scaled = Bitmap.createScaledBitmap(frame, tw, th, true)
                        scaled
                    } else {
                        frame
                    }
                    val dir = File(context.cacheDir, "thumbs").apply { mkdirs() }
                    val tf = File(dir, "thumb-${System.currentTimeMillis()}.jpg")
                    FileOutputStream(tf).use { fos ->
                        outBmp.compress(Bitmap.CompressFormat.JPEG, 82, fos)
                    }
                    if (tf.exists() && tf.length() > 0L) {
                        thumbPath = tf.absolutePath
                    }
                }
                val res = mapOf<String, Any>(
                    "width" to width,
                    "height" to height,
                    "durationMs" to durMs,
                    "thumbPath" to (thumbPath ?: ""),
                )
                mainHandler.post { result.success(res) }
            } catch (_: Exception) {
                mainHandler.post { result.success(null) }
            } finally {
                if (scaled != null && scaled !== frame) scaled?.recycle()
                frame?.recycle()
                try {
                    ret.release()
                } catch (_: Exception) {}
            }
        }
    }
}
