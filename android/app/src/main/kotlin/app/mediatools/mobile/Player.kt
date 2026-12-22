package app.mediatools.mobile

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.AudioAttributes
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import io.flutter.view.TextureRegistry

/** Plays one file into a Flutter texture. */
class Preview(context: Context, textures: TextureRegistry, private val emit: (Map<String, Any?>) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val screen = textures.createSurfaceProducer()
    val id: Long = screen.id()
    private val player = ExoPlayer.Builder(context)
        // Local files need no long buffer: this keeps memory low.
        .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(2_000, 5_000, 250, 500).build())
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .build()
    private var shown: VideoSize? = null
    private val tick = object : Runnable {
        override fun run() {
            tell()
            main.postDelayed(this, 100)
        }
    }

    init {
        screen.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() = player.setVideoSurface(screen.surface)
            override fun onSurfaceCleanup() = player.setVideoSurface(null)
        })
        player.setSeekParameters(SeekParameters.EXACT)
        player.setVideoSurface(screen.surface)
        player.addListener(object : Player.Listener {
            override fun onVideoSizeChanged(size: VideoSize) {
                // Setting the surface makes the player announce the size again: answering that too would never end.
                if (size.width <= 0 || size.height <= 0 || size == shown) return
                shown = size
                screen.setSize(size.width, size.height)
                player.setVideoSurface(screen.surface)
                val turn = if (screen.handlesCropAndRotation()) 0 else player.videoFormat?.rotationDegrees ?: 0
                emit(mapOf("type" to "player", "id" to id, "width" to (size.width * size.pixelWidthHeightRatio).toDouble(), "height" to size.height.toDouble(), "turn" to turn))
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                main.removeCallbacks(tick)
                if (isPlaying) main.post(tick) else tell()
            }

            override fun onPlaybackStateChanged(state: Int) = tell()
            override fun onPlayerError(error: PlaybackException) = emit(mapOf("type" to "player", "id" to id, "error" to error.errorCodeName))
        })
    }

    private fun tell() = emit(
        mapOf(
            "type" to "player", "id" to id, "playing" to player.isPlaying, "ended" to (player.playbackState == Player.STATE_ENDED),
            "position" to player.currentPosition / 1000.0, "duration" to if (player.duration == C.TIME_UNSET) null else player.duration / 1000.0,
        ),
    )

    fun open(uri: Uri, play: Boolean) {
        player.setMediaItem(MediaItem.fromUri(uri))
        player.playWhenReady = play
        player.prepare()
    }

    fun play(on: Boolean) {
        if (on && player.playbackState == Player.STATE_ENDED) player.seekTo(0)
        player.playWhenReady = on
    }

    fun seek(seconds: Double) {
        player.seekTo((seconds * 1000).toLong())
        tell()
    }

    fun close() {
        main.removeCallbacks(tick)
        player.release()
        screen.release()
    }
}
