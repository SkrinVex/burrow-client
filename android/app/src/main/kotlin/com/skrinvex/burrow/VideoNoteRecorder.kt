package com.skrinvex.burrow

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.annotation.OptIn
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.ExperimentalPersistentRecording
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Запись видеосообщений-кружков через CameraX + SurfaceTextureEntry (`burrow/camera`).
 */
class VideoNoteRecorder(
    private val appContext: Context,
    private val engine: FlutterEngine,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)

    private var activity: Activity? = null
    private var provider: ProcessCameraProvider? = null
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var previewSurface: Surface? = null
    private var preview: Preview? = null
    private var videoCapture: VideoCapture<Recorder>? = null
    private var recording: Recording? = null
    private var sessionLifecycle: RecorderLifecycle? = null

    private var currentCamera = "front"
    private var videoFile: File? = null
    private var startedAtMs = 0L
    private var canceled = false
    private var detached = false
    private var sessionGen = 0

    private var pendingPermArgs: Map<*, *>? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingStopResult: MethodChannel.Result? = null

    private class RecorderLifecycle : LifecycleOwner {
        val registry = LifecycleRegistry(this)
        override val lifecycle: Lifecycle get() = registry
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listCameras" -> handleListCameras(result)
                "startVideoNote" -> handleStartVideoNote(call.arguments as? Map<*, *>, result)
                "flipCamera" -> handleFlipCamera(result)
                "stopVideoNote" -> handleStopVideoNote(result)
                "cancelVideoNote" -> {
                    sessionGen++
                    val pendingStop = pendingStopResult
                    pendingStopResult = null
                    cleanupSession(deleteFile = true)
                    pendingStop?.error("canceled", "Запись отменена", null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun setActivity(act: Activity?) {
        activity = act
    }

    fun detach() {
        detached = true
        sessionGen++
        channel.setMethodCallHandler(null)
        val perm = pendingPermResult
        pendingPermResult = null
        pendingPermArgs = null
        perm?.error("canceled", "Запись отменена", null)
        val stop = pendingStopResult
        pendingStopResult = null
        cleanupSession(deleteFile = true)
        stop?.error("canceled", "Запись отменена", null)
        activity = null
        ioExecutor.shutdownNow()
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERM_REQUEST_CODE) return false
        val res = pendingPermResult ?: return true
        val args = pendingPermArgs
        pendingPermResult = null
        pendingPermArgs = null
        val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        if (!granted) {
            res.error("permission_denied", "Нужен доступ к камере и микрофону", null)
            return true
        }
        startVideoNoteInternal(args, res)
        return true
    }

    private fun handleListCameras(result: MethodChannel.Result) {
        val future = ProcessCameraProvider.getInstance(appContext)
        future.addListener({
            try {
                val p = future.get()
                val out = mutableListOf<Map<String, String>>()
                if (p.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)) {
                    out.add(mapOf("id" to "front", "label" to "Фронтальная", "facing" to "front"))
                }
                if (p.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) {
                    out.add(mapOf("id" to "back", "label" to "Основная", "facing" to "back"))
                }
                result.success(out)
            } catch (e: Exception) {
                result.error("camera_error", e.message ?: "Камера недоступна", null)
            }
        }, ContextCompat.getMainExecutor(appContext))
    }

    private fun handleStartVideoNote(args: Map<*, *>?, result: MethodChannel.Result) {
        val missing = mutableListOf<String>()
        if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.CAMERA)
        }
        if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.RECORD_AUDIO)
        }
        if (missing.isNotEmpty()) {
            val act = activity
            if (act == null || pendingPermResult != null) {
                result.error("permission_denied", "Нужен доступ к камере и микрофону", null)
                return
            }
            pendingPermArgs = args
            pendingPermResult = result
            ActivityCompat.requestPermissions(act, missing.toTypedArray(), PERM_REQUEST_CODE)
            return
        }
        startVideoNoteInternal(args, result)
    }

    @SuppressLint("MissingPermission")
    @OptIn(markerClass = [ExperimentalPersistentRecording::class])
    private fun startVideoNoteInternal(args: Map<*, *>?, result: MethodChannel.Result) {
        cleanupSession(deleteFile = true)
        canceled = false
        val gen = ++sessionGen
        currentCamera = when (args?.get("camera") as? String) {
            "back" -> "back"
            else -> "front"
        }

        val future = ProcessCameraProvider.getInstance(appContext)
        future.addListener({
            if (detached || canceled || gen != sessionGen) {
                result.error("canceled", "Запись отменена", null)
                return@addListener
            }
            try {
                val p = future.get()
                if (detached || canceled || gen != sessionGen) {
                    result.error("canceled", "Запись отменена", null)
                    return@addListener
                }
                provider = p
                val hasFront = p.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)
                val hasBack = p.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)
                if (!hasFront && !hasBack) {
                    result.error("no_camera", "Камера не найдена", null)
                    return@addListener
                }
                if (currentCamera == "front" && !hasFront) currentCamera = "back"
                if (currentCamera == "back" && !hasBack) currentCamera = "front"

                val entry = engine.renderer.createSurfaceTexture()
                textureEntry = entry
                entry.surfaceTexture().setDefaultBufferSize(480, 480)

                val prev = Preview.Builder().build()
                prev.setSurfaceProvider { req ->
                    val dim = req.resolution
                    entry.surfaceTexture().setDefaultBufferSize(dim.width, dim.height)
                    previewSurface?.release()
                    val surf = Surface(entry.surfaceTexture())
                    previewSurface = surf
                    req.provideSurface(surf, ContextCompat.getMainExecutor(appContext)) {
                        surf.release()
                        if (previewSurface === surf) previewSurface = null
                    }
                }
                preview = prev

                val recorder = Recorder.Builder()
                    .setQualitySelector(
                        QualitySelector.from(Quality.SD, FallbackStrategy.lowerQualityOrHigherThan(Quality.SD)),
                    )
                    .build()
                val capture = VideoCapture.withOutput(recorder)
                videoCapture = capture

                val life = RecorderLifecycle()
                sessionLifecycle = life
                life.registry.currentState = Lifecycle.State.CREATED
                life.registry.currentState = Lifecycle.State.STARTED
                life.registry.currentState = Lifecycle.State.RESUMED

                p.unbindAll()
                p.bindToLifecycle(life, selectorFor(currentCamera), prev, capture)

                val dir = File(appContext.cacheDir, "videonotes").apply { mkdirs() }
                val outFile = File(dir, "vn-${System.currentTimeMillis()}.mp4")
                videoFile = outFile
                startedAtMs = System.currentTimeMillis()

                var pending = recorder.prepareRecording(appContext, FileOutputOptions.Builder(outFile).build())
                if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                    pending = pending.withAudioEnabled()
                }
                recording = pending
                    .asPersistentRecording()
                    .start(ContextCompat.getMainExecutor(appContext)) { ev ->
                        if (ev is VideoRecordEvent.Finalize) {
                            onRecordingFinalized(ev)
                        }
                    }

                result.success(
                    mapOf(
                        "textureId" to entry.id(),
                        "width" to 480,
                        "height" to 480,
                        "camera" to currentCamera,
                    ),
                )
            } catch (e: Exception) {
                cleanupSession(deleteFile = true)
                result.error("camera_error", e.message ?: "Не удалось запустить камеру", null)
            }
        }, ContextCompat.getMainExecutor(appContext))
    }

    private fun handleFlipCamera(result: MethodChannel.Result) {
        val p = provider
        val prev = preview
        val capture = videoCapture
        val life = sessionLifecycle
        if (p == null || prev == null || capture == null || life == null) {
            result.error("not_recording", "Запись не активна", null)
            return
        }
        val next = if (currentCamera == "front") "back" else "front"
        val sel = selectorFor(next)
        try {
            if (!p.hasCamera(sel)) {
                result.success(mapOf("camera" to currentCamera))
                return
            }
            p.unbindAll()
            p.bindToLifecycle(life, sel, prev, capture)
            currentCamera = next
            result.success(mapOf("camera" to currentCamera))
        } catch (e: Exception) {
            result.error("camera_error", e.message ?: "Не удалось переключить камеру", null)
        }
    }

    private fun handleStopVideoNote(result: MethodChannel.Result) {
        val rec = recording
        if (rec == null || videoFile == null) {
            result.error("not_recording", "Запись не активна", null)
            return
        }
        if (pendingStopResult != null) {
            result.error("busy", "Остановка уже выполняется", null)
            return
        }
        pendingStopResult = result
        rec.stop()
    }

    private fun onRecordingFinalized(ev: VideoRecordEvent.Finalize) {
        val outFile = videoFile
        val stopRes = pendingStopResult
        pendingStopResult = null
        val wasCanceled = canceled
        cleanupSession(deleteFile = wasCanceled || ev.hasError())

        if (wasCanceled || stopRes == null) {
            outFile?.delete()
            stopRes?.error("canceled", "Запись отменена", null)
            return
        }
        if (ev.hasError() || outFile == null || !outFile.exists() || outFile.length() == 0L) {
            outFile?.delete()
            stopRes.error("record_failed", "Не удалось сохранить кружок", null)
            return
        }
        if (detached || ioExecutor.isShutdown) {
            outFile.delete()
            stopRes.error("canceled", "Запись отменена", null)
            return
        }

        val elapsedFallback = (System.currentTimeMillis() - startedAtMs).coerceAtLeast(500L)
        ioExecutor.execute {
            var durMs = elapsedFallback
            var width = 480
            var height = 480
            var thumbPath: String? = null
            val ret = MediaMetadataRetriever()
            try {
                ret.setDataSource(outFile.absolutePath)
                val d = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                if (d != null && d > 0) durMs = d
                val w = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 480
                val h = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 480
                val rot = ret.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                if (rot == 90 || rot == 270) {
                    width = h
                    height = w
                } else {
                    width = w
                    height = h
                }
                val bmp = ret.getFrameAtTime(0)
                if (bmp != null) {
                    val maxSide = maxOf(bmp.width, bmp.height)
                    val outBmp = if (maxSide > 640) {
                        val scale = 640.0 / maxSide.toDouble()
                        val sw = (bmp.width * scale).toInt().coerceAtLeast(1)
                        val sh = (bmp.height * scale).toInt().coerceAtLeast(1)
                        Bitmap.createScaledBitmap(bmp, sw, sh, true).also {
                            if (it !== bmp) bmp.recycle()
                        }
                    } else {
                        bmp
                    }
                    try {
                        val tf = File(outFile.parentFile, "vn-thumb-${System.currentTimeMillis()}.jpg")
                        FileOutputStream(tf).use { fos ->
                            outBmp.compress(Bitmap.CompressFormat.JPEG, 82, fos)
                        }
                        if (tf.exists() && tf.length() > 0) thumbPath = tf.absolutePath
                    } finally {
                        outBmp.recycle()
                    }
                }
            } catch (_: Exception) {
                // Отсутствие миниатюры не срывает отправку кружка.
            } finally {
                try {
                    ret.release()
                } catch (_: Exception) {}
            }

            mainHandler.post {
                stopRes.success(
                    mapOf(
                        "videoPath" to outFile.absolutePath,
                        "thumbPath" to (thumbPath ?: ""),
                        "durationMs" to durMs,
                        "width" to width,
                        "height" to height,
                    ),
                )
            }
        }
    }

    private fun cleanupSession(deleteFile: Boolean) {
        if (deleteFile) canceled = true
        try {
            recording?.close()
        } catch (_: Exception) {}
        recording = null
        try {
            provider?.unbindAll()
        } catch (_: Exception) {}
        preview = null
        videoCapture = null
        sessionLifecycle?.let {
            if (it.registry.currentState.isAtLeast(Lifecycle.State.CREATED)) {
                it.registry.currentState = Lifecycle.State.DESTROYED
            }
        }
        sessionLifecycle = null
        previewSurface?.release()
        previewSurface = null
        textureEntry?.release()
        textureEntry = null
        if (deleteFile) {
            videoFile?.delete()
            videoFile = null
        }
    }

    private fun selectorFor(cam: String): CameraSelector =
        if (cam == "back") CameraSelector.DEFAULT_BACK_CAMERA else CameraSelector.DEFAULT_FRONT_CAMERA

    companion object {
        const val CHANNEL = "burrow/camera"
        private const val PERM_REQUEST_CODE = 42071
    }
}
