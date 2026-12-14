package com.skrinvex.burrow

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import androidx.annotation.OptIn
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.MirrorMode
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
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * Запись видеосообщений-кружков через CameraX + SurfaceProducer (`burrow/camera`).
 * Звук пишется отдельным MediaRecorder с настройками как у голосовых (AudioSource.MIC,
 * 48 кГц, 128 кбит/с AAC-LC) и склеивается с видеодорожкой без перекодирования.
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
    private var textureProducer: TextureRegistry.SurfaceProducer? = null
    private var boundCamera: Camera? = null
    private var lastPreviewSize: Size? = null
    private var previewWidth = 480
    private var previewHeight = 480
    private var previewRotation = 0
    private var preview: Preview? = null
    private var videoCapture: VideoCapture<Recorder>? = null
    private var recording: Recording? = null
    private var sessionLifecycle: RecorderLifecycle? = null

    private var currentCamera = "front"
    private var videoFile: File? = null
    private var audioRecorder: MediaRecorder? = null
    private var audioFile: File? = null
    private var audioStarted = false
    private var videoStartNs = 0L
    private var audioStartNs = 0L

    private fun displayRotation(): Int {
        val act = activity ?: return Surface.ROTATION_0
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            act.display?.rotation ?: Surface.ROTATION_0
        } else {
            @Suppress("DEPRECATION")
            act.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_0
        }
    }

    private fun updatePreviewLayout(dim: Size? = lastPreviewSize, emit: Boolean = true) {
        val producer = textureProducer ?: return
        val d = dim ?: return
        lastPreviewSize = d
        val dispRot = displayRotation()
        val relRot = boundCamera?.cameraInfo?.getSensorRotationDegrees(dispRot) ?: 0
        val (w, h, rot) = if (producer.handlesCropAndRotation()) {
            val swap = (relRot % 180) != 0
            Triple(if (swap) d.height else d.width, if (swap) d.width else d.height, 0)
        } else {
            Triple(d.width, d.height, relRot)
        }
        previewWidth = w
        previewHeight = h
        previewRotation = rot
        if (emit) {
            val texId = producer.id()
            val mirrored = currentCamera == "front"
            val gen = layoutGen
            mainHandler.post {
                if (!detached && gen == layoutGen && textureProducer === producer) {
                    channel.invokeMethod(
                        "onPreviewLayout",
                        mapOf(
                            "textureId" to texId,
                            "width" to w,
                            "height" to h,
                            "rotation" to rot,
                            "mirrored" to mirrored,
                        ),
                    )
                }
            }
        }
    }

    private var startedAtMs = 0L
    private var canceled = false
    private var detached = false
    private var sessionGen = 0
    private var layoutGen = 0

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

    private fun attachSurfaceProvider(
        prev: Preview,
        producer: TextureRegistry.SurfaceProducer,
        gen: Int,
    ) {
        prev.setSurfaceProvider { req ->
            if (detached || canceled || gen != sessionGen || textureProducer !== producer) {
                req.willNotProvideSurface()
                return@setSurfaceProvider
            }
            try {
                val dim = req.resolution
                producer.setSize(dim.width, dim.height)
                updatePreviewLayout(dim, emit = true)
                val surf = producer.surface
                req.provideSurface(surf, ContextCompat.getMainExecutor(appContext)) {
                    // SurfaceProducer сам управляет Surface; освобождение выполняется в cleanupSession.
                }
            } catch (_: Exception) {
                try {
                    req.willNotProvideSurface()
                } catch (_: Exception) {}
            }
        }
    }

    private fun createVoiceMediaRecorder(out: File): MediaRecorder? {
        val mr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(appContext)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }
        return try {
            mr.setAudioSource(MediaRecorder.AudioSource.MIC)
            mr.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            mr.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            mr.setAudioSamplingRate(48_000)
            mr.setAudioEncodingBitRate(128_000)
            mr.setAudioChannels(1)
            mr.setOutputFile(out.absolutePath)
            mr.prepare()
            mr
        } catch (_: Exception) {
            try {
                mr.reset()
            } catch (_: Exception) {}
            try {
                mr.release()
            } catch (_: Exception) {}
            null
        }
    }

    private fun stopAndReleaseAudioRecorder(deleteFile: Boolean) {
        val ar = audioRecorder
        val started = audioStarted
        audioRecorder = null
        audioStarted = false
        var stopFailed = false
        if (ar != null) {
            if (started) {
                try {
                    ar.stop()
                } catch (_: Exception) {
                    stopFailed = true
                }
            }
            try {
                ar.release()
            } catch (_: Exception) {}
        }
        if (deleteFile || (ar != null && (!started || stopFailed))) {
            audioFile?.delete()
            audioFile = null
        }
    }

    @SuppressLint("MissingPermission")
    @OptIn(markerClass = [ExperimentalPersistentRecording::class])
    private fun startVideoNoteInternal(args: Map<*, *>?, result: MethodChannel.Result) {
        cleanupSession(deleteFile = true)
        canceled = false
        val gen = ++sessionGen
        layoutGen++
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

                val producer = engine.renderer.createSurfaceProducer()
                textureProducer = producer
                producer.setSize(480, 480)

                val dispRot = displayRotation()
                val prev = Preview.Builder().setTargetRotation(dispRot).build()
                val recorder = Recorder.Builder()
                    .setQualitySelector(
                        QualitySelector.from(Quality.SD, FallbackStrategy.lowerQualityOrHigherThan(Quality.SD)),
                    )
                    .build()
                val capture = VideoCapture.Builder(recorder)
                    .setTargetRotation(dispRot)
                    .setMirrorMode(MirrorMode.MIRROR_MODE_ON_FRONT_ONLY)
                    .build()
                preview = prev
                videoCapture = capture

                val life = RecorderLifecycle()
                sessionLifecycle = life
                life.registry.currentState = Lifecycle.State.CREATED
                life.registry.currentState = Lifecycle.State.STARTED
                life.registry.currentState = Lifecycle.State.RESUMED

                p.unbindAll()
                boundCamera = p.bindToLifecycle(life, selectorFor(currentCamera), prev, capture)
                attachSurfaceProvider(prev, producer, gen)
                updatePreviewLayout(emit = false)

                val dir = File(appContext.cacheDir, "videonotes").apply { mkdirs() }
                val stamp = System.currentTimeMillis()
                val outFile = File(dir, "vn-$stamp.mp4")
                videoFile = outFile
                startedAtMs = stamp
                videoStartNs = 0L
                audioStartNs = 0L
                audioStarted = false

                val hasAudioPerm = ContextCompat.checkSelfPermission(
                    appContext,
                    Manifest.permission.RECORD_AUDIO,
                ) == PackageManager.PERMISSION_GRANTED
                var useCameraXAudio = false
                var recAudioFile: File? = null
                if (hasAudioPerm) {
                    val aFile = File(dir, "vn-audio-$stamp.m4a")
                    val mr = createVoiceMediaRecorder(aFile)
                    if (mr != null) {
                        audioRecorder = mr
                        audioFile = aFile
                        recAudioFile = aFile
                    } else {
                        aFile.delete()
                        useCameraXAudio = true
                    }
                }

                var pending = recorder.prepareRecording(appContext, FileOutputOptions.Builder(outFile).build())
                if (useCameraXAudio && hasAudioPerm) {
                    pending = pending.withAudioEnabled()
                }
                recording = pending
                    .asPersistentRecording()
                    .start(ContextCompat.getMainExecutor(appContext)) { ev ->
                        when (ev) {
                            is VideoRecordEvent.Start -> {
                                if (detached || canceled || gen != sessionGen) return@start
                                videoStartNs = SystemClock.elapsedRealtimeNanos()
                                val ar = audioRecorder
                                if (ar != null && !audioStarted) {
                                    try {
                                        ar.start()
                                        audioStartNs = SystemClock.elapsedRealtimeNanos()
                                        audioStarted = true
                                    } catch (_: Exception) {
                                        stopAndReleaseAudioRecorder(deleteFile = true)
                                    }
                                }
                            }
                            is VideoRecordEvent.Finalize -> onRecordingFinalized(ev, gen, outFile, recAudioFile)
                        }
                    }

                result.success(
                    mapOf(
                        "textureId" to producer.id(),
                        "width" to previewWidth,
                        "height" to previewHeight,
                        "rotation" to previewRotation,
                        "mirrored" to (currentCamera == "front"),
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
        val prod = textureProducer
        if (p == null || prev == null || capture == null || life == null || prod == null) {
            result.error("not_recording", "Запись не активна", null)
            return
        }
        val prevCam = currentCamera
        val next = if (prevCam == "front") "back" else "front"
        val sel = selectorFor(next)
        try {
            if (!p.hasCamera(sel)) {
                result.success(
                    mapOf(
                        "camera" to currentCamera,
                        "width" to previewWidth,
                        "height" to previewHeight,
                        "rotation" to previewRotation,
                        "mirrored" to (currentCamera == "front"),
                    ),
                )
                return
            }
            val dispRot = displayRotation()
            prev.targetRotation = dispRot
            capture.targetRotation = dispRot
            prev.setSurfaceProvider(null)
            p.unbindAll()
            boundCamera = p.bindToLifecycle(life, sel, prev, capture)
            currentCamera = next
            layoutGen++
            attachSurfaceProvider(prev, prod, sessionGen)
            updatePreviewLayout(emit = false)
            result.success(
                mapOf(
                    "camera" to currentCamera,
                    "width" to previewWidth,
                    "height" to previewHeight,
                    "rotation" to previewRotation,
                    "mirrored" to (currentCamera == "front"),
                ),
            )
        } catch (e: Exception) {
            try {
                p.unbindAll()
                boundCamera = p.bindToLifecycle(life, selectorFor(prevCam), prev, capture)
                currentCamera = prevCam
                layoutGen++
                attachSurfaceProvider(prev, prod, sessionGen)
                updatePreviewLayout(emit = false)
            } catch (_: Exception) {}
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
        stopAndReleaseAudioRecorder(deleteFile = false)
        pendingStopResult = result
        rec.stop()
    }

    private fun readSampleWithResize(
        ext: MediaExtractor,
        currentBuf: ByteBuffer,
        onResize: (ByteBuffer) -> Unit,
    ): Int {
        var buf = currentBuf
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val needed = ext.sampleSize
            if (needed > buf.capacity() && needed <= 4 * 1024 * 1024) {
                buf = ByteBuffer.allocateDirect(needed.toInt())
                onResize(buf)
            }
        }
        while (true) {
            buf.clear()
            try {
                return ext.readSampleData(buf, 0)
            } catch (e: IllegalArgumentException) {
                val nextCap = buf.capacity() * 2
                if (nextCap > 4 * 1024 * 1024) throw e
                buf = ByteBuffer.allocateDirect(nextCap)
                onResize(buf)
            }
        }
    }

    private fun findTrack(ext: MediaExtractor, mimePrefix: String): Pair<Int, MediaFormat>? {
        for (i in 0 until ext.trackCount) {
            val fmt = ext.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME).orEmpty()
            if (mime.startsWith(mimePrefix)) {
                return i to fmt
            }
        }
        return null
    }

    private fun muxVideoAndAudio(
        videoSrc: File,
        audioSrc: File,
        muxDest: File,
        audioOffsetUs: Long,
        orientationHint: Int,
    ): Boolean {
        val vExt = MediaExtractor()
        val aExt = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxStarted = false
        try {
            vExt.setDataSource(videoSrc.absolutePath)
            aExt.setDataSource(audioSrc.absolutePath)
            val (vIdx, vFmt) = findTrack(vExt, "video/") ?: return false
            val (aIdx, aFmt) = findTrack(aExt, "audio/") ?: return false
            vExt.selectTrack(vIdx)
            aExt.selectTrack(aIdx)

            val vFirstUs = vExt.sampleTime
            val aFirstUs = aExt.sampleTime
            if (vFirstUs < 0L || aFirstUs < 0L) return false

            var hasV = true
            var nextVPts = 0L
            var hasA = true
            var nextAPts = audioOffsetUs
            while (hasA && nextAPts < 0L) {
                aExt.advance()
                val rawA = aExt.sampleTime
                if (rawA < 0L) {
                    hasA = false
                } else {
                    nextAPts = (rawA - aFirstUs) + audioOffsetUs
                }
            }
            if (!hasA) return false

            muxer = MediaMuxer(muxDest.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            if (orientationHint == 90 || orientationHint == 180 || orientationHint == 270) {
                muxer.setOrientationHint(orientationHint)
            }
            val muxVTrack = muxer.addTrack(vFmt)
            val muxATrack = muxer.addTrack(aFmt)
            muxer.start()
            muxStarted = true

            var buf = ByteBuffer.allocateDirect(512 * 1024)
            val info = MediaCodec.BufferInfo()
            var lastVPtsUs = -1L
            var lastAPtsUs = -1L

            while (hasV || hasA) {
                if (!hasV && lastVPtsUs >= 0L && nextAPts > lastVPtsUs + 150_000L) {
                    break
                }
                val writeVideo = hasV && (!hasA || nextVPts <= nextAPts)
                if (writeVideo) {
                    val size = readSampleWithResize(vExt, buf) { buf = it }
                    if (size < 0) {
                        hasV = false
                        continue
                    }
                    var pts = nextVPts
                    if (pts <= lastVPtsUs) pts = lastVPtsUs + 1L
                    lastVPtsUs = pts
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = pts
                    info.flags = if ((vExt.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                        MediaCodec.BUFFER_FLAG_KEY_FRAME
                    } else {
                        0
                    }
                    buf.limit(size)
                    buf.position(0)
                    muxer.writeSampleData(muxVTrack, buf, info)
                    vExt.advance()
                    val rawNextV = vExt.sampleTime
                    if (rawNextV < 0L) {
                        hasV = false
                    } else {
                        nextVPts = (rawNextV - vFirstUs).coerceAtLeast(0L)
                    }
                } else {
                    val size = readSampleWithResize(aExt, buf) { buf = it }
                    if (size < 0) {
                        hasA = false
                        continue
                    }
                    val monoPts = if (nextAPts <= lastAPtsUs) lastAPtsUs + 1L else nextAPts
                    lastAPtsUs = monoPts
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = monoPts
                    info.flags = if ((aExt.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                        MediaCodec.BUFFER_FLAG_KEY_FRAME
                    } else {
                        0
                    }
                    buf.limit(size)
                    buf.position(0)
                    muxer.writeSampleData(muxATrack, buf, info)
                    aExt.advance()
                    while (true) {
                        val rawNextA = aExt.sampleTime
                        if (rawNextA < 0L) {
                            hasA = false
                            break
                        }
                        val candidate = (rawNextA - aFirstUs) + audioOffsetUs
                        if (candidate >= 0L) {
                            nextAPts = candidate
                            break
                        }
                        aExt.advance()
                    }
                }
            }
            if (lastVPtsUs < 0L || lastAPtsUs < 0L) return false

            muxer.stop()
            muxStarted = false
            return muxDest.exists() && muxDest.length() > 0L
        } catch (_: Exception) {
            return false
        } finally {
            try {
                if (muxStarted) muxer?.stop()
            } catch (_: Exception) {}
            try {
                muxer?.release()
            } catch (_: Exception) {}
            try {
                vExt.release()
            } catch (_: Exception) {}
            try {
                aExt.release()
            } catch (_: Exception) {}
        }
    }

    private fun onRecordingFinalized(
        ev: VideoRecordEvent.Finalize,
        gen: Int,
        recVideoFile: File,
        recAudioFile: File?,
    ) {
        if (gen != sessionGen) {
            recVideoFile.delete()
            recAudioFile?.delete()
            return
        }
        val wasCanceled = canceled
        val outFile = videoFile ?: recVideoFile
        videoFile = null
        stopAndReleaseAudioRecorder(deleteFile = wasCanceled || ev.hasError())
        val outAudio = audioFile
        audioFile = null
        val vStartNs = videoStartNs
        val aStartNs = audioStartNs
        val stopRes = pendingStopResult
        pendingStopResult = null
        cleanupSession(deleteFile = wasCanceled || ev.hasError())

        if (wasCanceled || stopRes == null) {
            outFile.delete()
            outAudio?.delete()
            stopRes?.error("canceled", "Запись отменена", null)
            return
        }
        if (ev.hasError() || !outFile.exists() || outFile.length() == 0L) {
            outFile.delete()
            outAudio?.delete()
            stopRes.error("record_failed", "Не удалось сохранить кружок", null)
            return
        }
        if (detached || ioExecutor.isShutdown) {
            outFile.delete()
            outAudio?.delete()
            stopRes.error("canceled", "Запись отменена", null)
            return
        }

        val elapsedFallback = (System.currentTimeMillis() - startedAtMs).coerceAtLeast(500L)
        ioExecutor.execute {
            var finalFile = outFile
            if (outAudio != null && outAudio.exists() && outAudio.length() > 0L) {
                var rotHint = 0
                val rotRet = MediaMetadataRetriever()
                try {
                    rotRet.setDataSource(outFile.absolutePath)
                    rotHint = rotRet.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                } catch (_: Exception) {
                } finally {
                    try {
                        rotRet.release()
                    } catch (_: Exception) {}
                }
                val offsetUs = if (vStartNs > 0L && aStartNs > 0L) {
                    ((aStartNs - vStartNs) / 1000L).coerceIn(-500_000L, 500_000L)
                } else {
                    0L
                }
                val muxed = File(outFile.parentFile, "vn-mux-${System.currentTimeMillis()}.mp4")
                if (muxVideoAndAudio(outFile, outAudio, muxed, offsetUs, rotHint)) {
                    finalFile = muxed
                    outFile.delete()
                    outAudio.delete()
                } else {
                    muxed.delete()
                    outAudio.delete()
                }
            } else {
                outAudio?.delete()
            }

            var durMs = elapsedFallback
            var width = 480
            var height = 480
            var thumbPath: String? = null
            val ret = MediaMetadataRetriever()
            try {
                ret.setDataSource(finalFile.absolutePath)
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
                    val side = minOf(bmp.width, bmp.height).coerceAtLeast(1)
                    val cx = ((bmp.width - side) / 2).coerceAtLeast(0)
                    val cy = ((bmp.height - side) / 2).coerceAtLeast(0)
                    val cropped = if (bmp.width == side && bmp.height == side) {
                        bmp
                    } else {
                        Bitmap.createBitmap(bmp, cx, cy, side, side).also {
                            if (it !== bmp) bmp.recycle()
                        }
                    }
                    val outBmp = if (side != 480) {
                        Bitmap.createScaledBitmap(cropped, 480, 480, true).also {
                            if (it !== cropped) cropped.recycle()
                        }
                    } else {
                        cropped
                    }
                    try {
                        val tf = File(finalFile.parentFile, "vn-thumb-${System.currentTimeMillis()}.jpg")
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
                if (detached) {
                    finalFile.delete()
                    thumbPath?.takeIf { it.isNotEmpty() }?.let { File(it).delete() }
                    return@post
                }
                stopRes.success(
                    mapOf(
                        "videoPath" to finalFile.absolutePath,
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
        if (deleteFile) {
            canceled = true
            val staleStop = pendingStopResult
            pendingStopResult = null
            staleStop?.error("canceled", "Запись отменена", null)
        }
        layoutGen++
        stopAndReleaseAudioRecorder(deleteFile = deleteFile)
        try {
            preview?.setSurfaceProvider(null)
        } catch (_: Exception) {}
        try {
            recording?.close()
        } catch (_: Exception) {}
        recording = null
        try {
            provider?.unbindAll()
        } catch (_: Exception) {}
        boundCamera = null
        lastPreviewSize = null
        previewWidth = 480
        previewHeight = 480
        previewRotation = 0
        preview = null
        videoCapture = null
        sessionLifecycle?.let {
            if (it.registry.currentState.isAtLeast(Lifecycle.State.CREATED)) {
                it.registry.currentState = Lifecycle.State.DESTROYED
            }
        }
        sessionLifecycle = null
        try {
            textureProducer?.release()
        } catch (_: Exception) {}
        textureProducer = null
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
