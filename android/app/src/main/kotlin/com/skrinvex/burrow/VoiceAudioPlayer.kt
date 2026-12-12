package com.skrinvex.burrow

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs

/**
 * Плеер голосовых на Android поверх Media3 ExoPlayer.
 * В отличие от MediaPlayer не прогоняет звук 1× через time-stretch и держит медиапоток речи.
 */
object VoiceAudioPlayer {
    private const val CHANNEL = "burrow/voice"
    private const val TICK_MS = 150L

    private val mainHandler = Handler(Looper.getMainLooper())

    private var appContext: Context? = null
    private var attachedEngine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var player: ExoPlayer? = null
    private var lastPlaying: Boolean? = null
    private var switching = false

    private val engineListener = object : FlutterEngine.EngineLifecycleListener {
        override fun onPreEngineRestart() {
            releasePlayer()
        }

        override fun onEngineWillDestroy() {
            releasePlayer()
            channel?.setMethodCallHandler(null)
            channel = null
            attachedEngine = null
        }
    }

    private val ticker = object : Runnable {
        override fun run() {
            val p = player ?: return
            if (!p.isPlaying) return
            emit("position", p.currentPosition.coerceAtLeast(0L))
            mainHandler.postDelayed(this, TICK_MS)
        }
    }

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            val p = player ?: return
            if (switching) return
            when (playbackState) {
                Player.STATE_READY -> {
                    if (p.duration != C.TIME_UNSET && p.duration > 0L) {
                        emit("duration", p.duration)
                    }
                    syncState(p)
                }
                Player.STATE_ENDED -> {
                    stopTicker()
                    lastPlaying = false
                    emit("complete", null)
                }
                Player.STATE_BUFFERING, Player.STATE_IDLE -> syncState(p)
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            val p = player ?: return
            if (isPlaying) startTicker() else stopTicker()
            if (!switching) syncState(p)
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            val p = player ?: return
            if (!switching) syncState(p)
        }

        override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
            val p = player ?: return
            if (!switching) syncState(p)
        }

        override fun onPlayerError(error: PlaybackException) {
            stopTicker()
            lastPlaying = false
            releasePlayer()
            emit("error", error.errorCodeName)
        }
    }

    fun attach(context: Context, flutterEngine: FlutterEngine) {
        appContext = context.applicationContext
        if (attachedEngine === flutterEngine) return
        attachedEngine?.let { prev ->
            prev.removeEngineLifecycleListener(engineListener)
            releasePlayer()
        }
        channel?.setMethodCallHandler(null)
        attachedEngine = flutterEngine
        flutterEngine.addEngineLifecycleListener(engineListener)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler(::handle)
        channel = ch
    }

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }
        val ctx = checkNotNull(appContext) { "VoiceAudioPlayer is not attached" }
        val attrs = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
            .build()
        return ExoPlayer.Builder(ctx)
            .setAudioAttributes(attrs, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
            .also {
                it.addListener(listener)
                player = it
            }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> {
                val path = call.argument<String>("path").orEmpty()
                val file = File(path)
                if (path.isEmpty() || !file.exists()) {
                    releasePlayer()
                    result.error("missing", "file not found", null)
                    return
                }
                val pos = (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                val speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f
                val p = ensurePlayer()
                stopTicker()
                lastPlaying = null
                switching = true
                try {
                    p.setMediaItem(MediaItem.fromUri(Uri.fromFile(file)), pos)
                    p.playbackParameters = paramsFor(speed)
                    p.prepare()
                    p.play()
                } finally {
                    switching = false
                }
                if (player === p) {
                    syncState(p)
                    result.success(lastPlaying == true)
                } else {
                    result.success(false)
                }
            }
            "pause" -> {
                player?.pause()
                result.success(null)
            }
            "resume" -> {
                val p = player
                if (p != null) {
                    if (p.playbackState == Player.STATE_ENDED) p.seekTo(0L)
                    p.play()
                }
                result.success(null)
            }
            "seek" -> {
                val pos = (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                player?.seekTo(pos)
                emit("position", pos)
                result.success(null)
            }
            "setSpeed" -> {
                val speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f
                player?.playbackParameters = paramsFor(speed)
                result.success(null)
            }
            "stop" -> {
                releasePlayer()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun paramsFor(speed: Float): PlaybackParameters =
        if (abs(speed - 1.0f) < 0.001f) {
            PlaybackParameters.DEFAULT
        } else {
            PlaybackParameters(speed.coerceIn(0.5f, 3.0f), 1.0f)
        }

    private fun syncState(p: ExoPlayer) {
        val playing = when (p.playbackState) {
            Player.STATE_READY -> p.isPlaying
            Player.STATE_BUFFERING -> p.playWhenReady &&
                p.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE
            else -> false
        }
        if (playing != lastPlaying) {
            lastPlaying = playing
            emit("state", playing)
        }
    }

    private fun startTicker() {
        mainHandler.removeCallbacks(ticker)
        mainHandler.postDelayed(ticker, TICK_MS)
    }

    private fun stopTicker() {
        mainHandler.removeCallbacks(ticker)
    }

    private fun releasePlayer() {
        stopTicker()
        val p = player
        player = null
        lastPlaying = null
        if (p != null) {
            p.removeListener(listener)
            p.stop()
            p.release()
        }
    }

    private fun emit(method: String, arg: Any?) {
        val send = {
            try {
                channel?.invokeMethod(method, arg)
            } catch (_: Throwable) {
            }
            Unit
        }
        if (Looper.myLooper() === Looper.getMainLooper()) send() else mainHandler.post { send() }
    }
}
