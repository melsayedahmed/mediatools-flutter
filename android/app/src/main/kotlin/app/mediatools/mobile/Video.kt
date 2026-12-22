package app.mediatools.mobile

import android.content.Context
import android.media.MediaCodecList
import android.media.MediaFormat
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.SpeedParameters
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.util.GlUtil
import androidx.media3.effect.Crop
import androidx.media3.effect.Presentation
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.muxer.Muxer
import androidx.media3.muxer.SeekableMuxerOutput
import androidx.media3.muxer.WebmMuxer
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import com.google.common.collect.ImmutableList
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class Clip(val uri: Uri, val probe: Probe)

/** Editing, converting and compressing video with the phone's video chip. */
object Video {
    private fun even(n: Double) = max(2, (n / 2).roundToInt() * 2)
    private fun evenFloor(n: Double) = max(2, floor(n / 2).toInt() * 2)

    /** The shorter side becomes [target]; the shape stays. */
    fun shortSide(w: Int, h: Int, target: Int): Pair<Int, Int> =
        if (w >= h) even(w.toDouble() * target / h) to even(target.toDouble()) else even(target.toDouble()) to even(h.toDouble() * target / w)

    /** What the file should be written as. AVI and MKV can be read here but only written by the server. */
    fun container(asked: String, clips: List<Clip>): String = when (val c = if (asked == "original") clips[0].probe.format else asked) {
        "webm", "mov" -> c
        else -> "mp4"
    }

    // ── The editor ──────────────────────────────────────────────────────

    /**
     * Every edit in one encode: join → keep or remove parts → crop → rotate →
     * resize → speed. Times count across all the clips in order.
     */
    fun edit(context: Context, clips: List<Clip>, o: Options, out: File, job: Job): String {
        val container = container(o.text("format"), clips)
        val single = clips.singleOrNull()
        val edits = listOf("trim", "cut", "crop", "rotate", "resize", "changeSpeed", "mute").filter { o.on(it) }
        for (c in clips) if (c.probe.video == null) throw Fail("NO_VIDEO_TRACK")

        // Edits that touch no picture keep the original quality and take a moment.
        if (single != null && (edits.isEmpty() || edits.size == 1)) {
            val v = single.probe.video
            val a = single.probe.audio
            val trim = o.on("trim") && o.text("precision") == "fast"
            if (o.on("mute") && !o.on("silentTrack") && Copy.fits(container, v, null)) {
                Copy.run(context, listOf(Copy.Part(single.uri, "video/")), out, container, job = job)
                return container
            }
            if ((trim || edits.isEmpty()) && Copy.fits(container, v, a)) {
                val parts = listOfNotNull(Copy.Part(single.uri, "video/"), a?.let { Copy.Part(single.uri, "audio/") })
                val from = if (trim) (o.number("trimStart") * 1e6).toLong() else 0
                val to = if (trim) (o.number("trimEnd") * 1e6).toLong() else Long.MAX_VALUE
                if (trim && from >= (single.probe.duration ?: 0.0) * 1e6) throw Fail("INVALID_OPTIONS", "range outside media")
                Copy.run(context, parts, out, container, from, to, job)
                return container
            }
        }

        val lengths = clips.map { it.probe.duration ?: throw Fail("CORRUPT_FILE", "unknown duration") }
        val total = lengths.sum()
        val start = if (o.on("trim")) o.number("trimStart") else 0.0
        val end = if (o.on("trim")) min(o.number("trimEnd"), total) else total
        val kept = (if (o.on("cut")) listOf(start to min(end, o.number("cutStart")), max(start, o.number("cutEnd")) to end) else listOf(start to end)).filter { it.second - it.first > 0.05 }
        if (kept.isEmpty()) throw Fail("INVALID_OPTIONS", "nothing left of the video")

        val first = clips[0].probe
        var w = first.width
        var h = first.height
        val effects = mutableListOf<Effect>()
        if (clips.size > 1) {
            w = even(w.toDouble())
            h = even(h.toDouble())
            effects += Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT)
        }
        if (o.on("crop")) {
            val r = cropRect(o, w, h)
            effects += Crop(2f * r[0] / w - 1, 2f * (r[0] + r[2]) / w - 1, 1 - 2f * (r[1] + r[3]) / h, 1 - 2f * r[1] / h)
            w = r[2]
            h = r[3]
            effects += Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_STRETCH_TO_FIT)
        }
        if (o.on("rotate")) {
            val b = ScaleAndRotateTransformation.Builder()
            when (o.text("rotation")) {
                "90" -> b.setRotationDegrees(270f)
                "180" -> b.setRotationDegrees(180f)
                "270" -> b.setRotationDegrees(90f)
                "flipH" -> b.setScale(-1f, 1f)
                "flipV" -> b.setScale(1f, -1f)
            }
            effects += b.build()
            if (o.text("rotation") == "90" || o.text("rotation") == "270") w = h.also { h = w }
        }
        if (o.on("resize")) {
            val target = o.text("target")
            val box = when (target) {
                "square" -> 1080 to 1080
                "portrait" -> 1080 to 1920
                "landscape" -> 1920 to 1080
                "custom" -> even(o.number("width")) to even(o.number("height"))
                else -> null
            }
            if (box == null) {
                val (nw, nh) = shortSide(w, h, target.removeSuffix("p").toInt())
                effects += Presentation.createForWidthAndHeight(nw, nh, Presentation.LAYOUT_STRETCH_TO_FIT)
                w = nw
                h = nh
            } else {
                w = box.first
                h = box.second
                effects += when (o.text("fit")) {
                    "cover" -> Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP)
                    "stretch" -> Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_STRETCH_TO_FIT)
                    else -> Fit(w, h, o.text("background"))
                }
            }
        }
        if (w % 2 != 0 || h % 2 != 0) {
            w = evenFloor(w.toDouble())
            h = evenFloor(h.toDouble())
            effects += Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_STRETCH_TO_FIT)
        }

        val speed = if (o.on("changeSpeed")) o.number("speed").toFloat() else 1f
        val muted = o.on("mute")
        val sound = !muted && clips.any { it.probe.audio != null }
        val fps = min(60f, first.fps ?: 30f)

        // The kept parts of the joined video, as parts of each clip.
        val items = mutableListOf<EditedMediaItem>()
        for ((a, b) in kept) {
            var offset = 0.0
            clips.forEachIndexed { i, c ->
                val from = max(a - offset, 0.0)
                val to = min(b - offset, lengths[i])
                offset += lengths[i]
                if (to - from <= 0.02) return@forEachIndexed
                val media = MediaItem.Builder().setUri(c.uri)
                if (from > 0 || to < lengths[i] - 0.001) {
                    media.setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder().setStartPositionUs((from * 1e6).toLong()).setEndPositionUs(if (to < lengths[i] - 0.001) (to * 1e6).toLong() else C.TIME_END_OF_SOURCE).build(),
                    )
                }
                val item = EditedMediaItem.Builder(media.build())
                    .setEffects(Effects(ImmutableList.of(), ImmutableList.copyOf(effects)))
                    .setRemoveAudio(!sound)
                if (speed != 1f) item.setSpeed(SpeedParameters(ConstantSpeed(speed), o.on("keepPitch")))
                if (speed > 1f || clips.size > 1) item.setFrameRate(max(1, fps.roundToInt()))
                items += item.build()
            }
        }

        val withAudio = sound || muted && o.on("silentTrack")
        val pixels = w.toDouble() * h
        // Encoding again needs a little more room than the original took, but no more than that.
        val own = clips.maxOf { (it.probe.videoBitrate ?: 0).toDouble() * pixels / max(1, it.probe.width * it.probe.height) }
        val bitrate = min(pixels * fps * 0.12, if (own > 0) max(own * 1.6, pixels * fps * 0.03) else Double.MAX_VALUE)
        export(
            context, items, withAudio, container, bitrate, 192_000, out, job,
            hdr = clips.any { it.probe.hdr },
            // Only the part up to the next full picture is encoded; the rest is copied.
            quickTrim = single != null && edits == listOf("trim") && container == "mp4" && first.format == "mp4" && first.video?.mime == MimeTypes.VIDEO_H264,
        )
        return container
    }

    private class ConstantSpeed(private val value: Float) : SpeedProvider {
        override fun getSpeed(timeUs: Long) = value
        override fun getNextSpeedChangeTimeUs(timeUs: Long) = C.TIME_UNSET
    }

    /** x, y, width, height. */
    private fun cropRect(o: Options, w: Int, h: Int): IntArray {
        if (o.text("aspect") == "custom") {
            val x = o.number("cropX").toInt()
            val y = o.number("cropY").toInt()
            if (x >= w - 2 || y >= h - 2) throw Fail("INVALID_OPTIONS", "crop starts outside the picture")
            return intArrayOf(x, y, evenFloor(min(o.number("cropWidth"), (w - x).toDouble())), evenFloor(min(o.number("cropHeight"), (h - y).toDouble())))
        }
        val (a, b) = o.text("aspect").split(":").map { it.toDouble() }
        val ratio = a / b
        val wide = w.toDouble() / h > ratio
        val ch = if (wide) evenFloor(h.toDouble()) else min(evenFloor(w / ratio), evenFloor(h.toDouble()))
        val cw = if (wide) min(evenFloor(h * ratio), evenFloor(w.toDouble())) else evenFloor(w.toDouble())
        fun place(free: Int) = when (o.text("anchor")) {
            "start" -> 0
            "end" -> free
            else -> free / 2
        }
        return intArrayOf(place(w - cw), place(h - ch), cw, ch)
    }

    // ── Converting and compressing ──────────────────────────────────────

    fun convert(context: Context, clip: Clip, o: Options, out: File, job: Job): String {
        val container = container(o.text("format"), listOf(clip))
        val p = clip.probe
        if (p.video == null) throw Fail("NO_VIDEO_TRACK")
        val same = o.text("resolution") == "original" && o.text("fps") == "original"
        // Only the wrapping changes: nothing to encode.
        if (same && o.text("quality") != "small" && Copy.fits(container, p.video, p.audio) && (container == "webm" || p.video.mime == MimeTypes.VIDEO_H264)) {
            Copy.run(context, listOfNotNull(Copy.Part(clip.uri, "video/"), p.audio?.let { Copy.Part(clip.uri, "audio/") }), out, container, job = job)
            return container
        }
        val (w, h) = if (o.text("resolution") == "original") evenFloor(p.width.toDouble()) to evenFloor(p.height.toDouble()) else shortSide(p.width, p.height, o.text("resolution").toInt())
        val fps = o.text("fps").toFloatOrNull()
        val per = when (o.text("quality")) {
            "high" -> 0.14
            "small" -> 0.05
            else -> 0.09
        }
        encode(context, clip, w, h, fps, container, w.toDouble() * h * min(fps ?: 60f, p.fps ?: 30f) * per, if (o.text("quality") == "small") 96_000 else 160_000, out, job)
        return container
    }

    fun compress(context: Context, clip: Clip, o: Options, out: File, job: Job): String {
        val p = clip.probe
        if (p.video == null) throw Fail("NO_VIDEO_TRACK")
        val container = container(o.text("format"), listOf(clip))
        val target = o.text("resolution").toIntOrNull()
        val (w, h) = if (target != null && target < min(p.width, p.height)) shortSide(p.width, p.height, target) else evenFloor(p.width.toDouble()) to evenFloor(p.height.toDouble())
        val (share, per, audio) = when (o.text("level")) {
            "light" -> Triple(0.65, 0.085, 128_000)
            "strong" -> Triple(0.25, 0.032, 64_000)
            else -> Triple(0.42, 0.055, 96_000)
        }
        val pixels = w.toDouble() * h
        val own = (p.videoBitrate ?: Int.MAX_VALUE).toDouble() * share
        encode(context, clip, w, h, null, container, max(120_000.0, min(own, pixels * min(60f, p.fps ?: 30f) * per)), audio, out, job)
        return container
    }

    private fun encode(context: Context, clip: Clip, w: Int, h: Int, fps: Float?, container: String, bitrate: Double, audioBitrate: Int, out: File, job: Job) {
        val effects = ImmutableList.of<Effect>(Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_STRETCH_TO_FIT))
        val item = EditedMediaItem.Builder(MediaItem.fromUri(clip.uri)).setEffects(Effects(ImmutableList.of(), effects))
        if (fps != null) item.setFrameRate(fps.roundToInt())
        export(context, listOf(item.build()), clip.probe.audio != null, container, bitrate, audioBitrate, out, job, hdr = clip.probe.hdr)
    }

    // ── Export ──────────────────────────────────────────────────────────

    /** VP9 when the phone has a chip for it; VP8 is much quicker without one. */
    private val webmVideo: String by lazy {
        val f = MediaFormat.createVideoFormat(MimeTypes.VIDEO_VP9, 1280, 720)
        val hardware = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { it.isEncoder && it.isHardwareAccelerated && MimeTypes.VIDEO_VP9 in it.supportedTypes && it.getCapabilitiesForType(MimeTypes.VIDEO_VP9).isFormatSupported(f) }
        if (hardware) MimeTypes.VIDEO_VP9 else MimeTypes.VIDEO_VP8
    }

    private class WebmFactory : Muxer.Factory {
        override fun create(path: String): Muxer = Copy.Webm(WebmMuxer.Builder(SeekableMuxerOutput.of(path)).build())
        override fun getSupportedSampleMimeTypes(trackType: Int): ImmutableList<String> = when (trackType) {
            C.TRACK_TYPE_VIDEO -> ImmutableList.of(MimeTypes.VIDEO_VP8, MimeTypes.VIDEO_VP9)
            C.TRACK_TYPE_AUDIO -> ImmutableList.of(MimeTypes.AUDIO_OPUS, MimeTypes.AUDIO_VORBIS)
            else -> ImmutableList.of()
        }
    }

    private fun export(
        context: Context, items: List<EditedMediaItem>, audio: Boolean, container: String, bitrate: Double, audioBitrate: Int, out: File, job: Job,
        hdr: Boolean = false, quickTrim: Boolean = false,
    ) {
        // Turning HDR into ordinary colours needs this from the graphics chip.
        if (hdr && !GlUtil.isYuvTargetExtensionSupported()) throw Fail("OPERATION_NOT_SUPPORTED", "no HDR conversion on this phone")
        val types = if (audio) setOf(C.TRACK_TYPE_VIDEO, C.TRACK_TYPE_AUDIO) else setOf(C.TRACK_TYPE_VIDEO)
        val composition = Composition.Builder(EditedMediaItemSequence.Builder(types).addItems(items).build())
            .setHdrMode(if (hdr) Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL else Composition.HDR_MODE_KEEP_HDR)
            .build()

        val thread = HandlerThread("export").apply { start() }
        val handler = Handler(thread.looper)
        val done = CountDownLatch(1)
        var failure: Throwable? = null
        var transformer: Transformer? = null
        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate.coerceIn(100_000.0, 80_000_000.0).toInt()).build())
            .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(audioBitrate).build())
            .setEnableFallback(true)
            .build()
        handler.post {
            try {
                val b = Transformer.Builder(context)
                    .setLooper(thread.looper)
                    .setEncoderFactory(encoders)
                    .setVideoMimeType(if (container == "webm") webmVideo else MimeTypes.VIDEO_H264)
                    .setAudioMimeType(if (container == "webm") MimeTypes.AUDIO_OPUS else MimeTypes.AUDIO_AAC)
                    .experimentalSetTrimOptimizationEnabled(quickTrim)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) = done.countDown()
                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            failure = exportException
                            done.countDown()
                        }
                    })
                // WebM can't say "turn this", so tall video has to be written tall.
                if (container == "webm") b.setMuxerFactory(WebmFactory()).setPortraitEncodingEnabled(true)
                transformer = b.build().also { it.start(composition, out.path) }
            } catch (e: Exception) {
                failure = e
                done.countDown()
            }
        }
        val holder = ProgressHolder()
        try {
            while (!done.await(150, TimeUnit.MILLISECONDS)) {
                if (job.cancelled) throw Cancelled()
                handler.post {
                    val t = transformer ?: return@post
                    if (done.count > 0 && t.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) job.progress(holder.progress / 100f)
                }
            }
        } finally {
            val stopped = CountDownLatch(1)
            handler.post {
                if (done.count > 0) runCatching { transformer?.cancel() }
                stopped.countDown()
            }
            stopped.await(5, TimeUnit.SECONDS)
            thread.quitSafely()
        }
        failure?.let { throw explain(it) }
        if (container == "mov") Copy.asQuickTime(out)
    }

    private fun explain(e: Throwable): Fail {
        val code = (e as? ExportException)?.errorCode
        Log.w("MediaTools", "export failed", e)
        return Fail(
            when (code) {
                ExportException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, ExportException.ERROR_CODE_DECODER_INIT_FAILED -> "UNSUPPORTED_FORMAT"
                ExportException.ERROR_CODE_DECODING_FAILED, ExportException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE -> "CORRUPT_FILE"
                ExportException.ERROR_CODE_ENCODING_FORMAT_UNSUPPORTED, ExportException.ERROR_CODE_ENCODER_INIT_FAILED -> "OPERATION_NOT_SUPPORTED"
                else -> "PROCESSING_FAILED"
            },
            "${(e as? ExportException)?.errorCodeName ?: e.javaClass.simpleName}: ${e.cause?.message ?: e.message}", e,
        )
    }
}
