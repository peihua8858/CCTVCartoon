package cn.qorder.animation.cctv_animation

import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

class HlsPlayerPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var textures: TextureRegistry
    private val players = mutableMapOf<Long, HlsMediaPlayer>()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "cn.qorder.animation/hls_player")
        channel.setMethodCallHandler(this)
        textures = binding.textureRegistry
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
        val textureId = (args["textureId"] as? Number)?.toLong()
        when (call.method) {
            "initialize" -> {
                val url = args["url"] as? String
                val uri = url?.let(Uri::parse)
                if (uri == null || uri.scheme != "https" || uri.host.isNullOrEmpty()) {
                    result.error("invalid_url", "仅允许有效的 HTTPS 视频地址", null)
                    return
                }
                try {
                    val player = HlsMediaPlayer(textures, channel, mainHandler, uri.toString())
                    players[player.textureId] = player
                    result.success(mapOf("textureId" to player.textureId))
                    player.prepare()
                } catch (error: Exception) {
                    result.error("initialize_failed", error.message, null)
                }
            }
            "play", "pause", "dispose" -> {
                val player = textureId?.let(players::get)
                if (player == null) {
                    result.error("missing_player", "播放器实例不存在", null)
                    return
                }
                try {
                    when (call.method) {
                        "play" -> player.play()
                        "pause" -> player.pause()
                        "dispose" -> {
                            player.dispose()
                            players.remove(player.textureId)
                        }
                    }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("player_operation_failed", error.message, null)
                }
            }
            "seekTo" -> {
                val player = textureId?.let(players::get)
                val position = (args["position"] as? Number)?.toLong()
                if (player == null || position == null) {
                    result.error("invalid_seek", "无法跳转播放位置", null)
                    return
                }
                try {
                    player.seekToPosition(position)
                    result.success(null)
                } catch (error: Exception) {
                    result.error("seek_failed", error.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        players.values.forEach(HlsMediaPlayer::dispose)
        players.clear()
    }
}

private class HlsMediaPlayer(
    private val textures: TextureRegistry,
    private val channel: MethodChannel,
    private val handler: Handler,
    url: String,
) : MediaPlayer() {
    val textureId: Long
    private val entry: TextureRegistry.SurfaceTextureEntry
    private var prepared = false
    private var playing = false
    private var released = false

    init {
        entry = textures.createSurfaceTexture()
        textureId = entry.id()
        entry.surfaceTexture().setDefaultBufferSize(1920, 1080)
        setSurface(android.view.Surface(entry.surfaceTexture()))
        setAudioAttributes(
            AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .build(),
        )
        setOnPreparedListener {
            prepared = true
            emit("prepared", mapOf("duration" to duration, "width" to videoWidth, "height" to videoHeight))
            startProgressUpdates()
        }
        setOnVideoSizeChangedListener { _, width, height ->
            emit("videoSize", mapOf("width" to width, "height" to height))
        }
        setOnCompletionListener {
            playing = false
            handler.removeCallbacks(progressUpdates)
            emit("playingChanged", mapOf("playing" to false))
            emit("completed", emptyMap())
        }
        setOnErrorListener { _, what, extra ->
            emit("error", mapOf("message" to "视频解码或网络播放失败（$what/$extra）"))
            true
        }
        setOnInfoListener { _, what, _ ->
            when (what) {
                MEDIA_INFO_BUFFERING_START -> emit("bufferingChanged", mapOf("buffering" to true))
                MEDIA_INFO_BUFFERING_END -> emit("bufferingChanged", mapOf("buffering" to false))
            }
            true
        }
        setDataSource(url)
    }

    override fun prepare() {
        prepareAsync()
    }

    fun play() {
        if (!prepared || released) return
        start()
        updatePlaying(true)
        startProgressUpdates()
    }

    override fun pause() {
        if (!prepared || released) return
        super.pause()
        updatePlaying(false)
    }

    fun seekToPosition(position: Long) {
        if (!prepared || released) return
        val target = position.coerceIn(0L, duration.toLong())
        super.seekTo(target, MediaPlayer.SEEK_CLOSEST)
    }

    private fun updatePlaying(value: Boolean) {
        if (playing != value) {
            playing = value
            emit("playingChanged", mapOf("playing" to value))
        }
    }

    private val progressUpdates = object : Runnable {
        override fun run() {
            if (released) return
            if (prepared) {
                val percent = if (duration > 0) currentPosition.toDouble() / duration else 0.0
                emit("progress", mapOf("position" to currentPosition, "buffered" to percent))
            }
            handler.postDelayed(this, 500)
        }
    }

    private fun startProgressUpdates() {
        handler.removeCallbacks(progressUpdates)
        handler.post(progressUpdates)
    }

    private fun emit(type: String, values: Map<String, Any>) {
        if (released) return
        channel.invokeMethod("event", mapOf("type" to type, "textureId" to textureId) + values)
    }

    fun dispose() {
        if (released) return
        released = true
        handler.removeCallbacks(progressUpdates)
        runCatching { super.stop() }
        release()
        entry.release()
    }

    private fun runCatching(block: () -> Unit) {
        try {
            block()
        } catch (_: IllegalStateException) {
        }
    }
}
