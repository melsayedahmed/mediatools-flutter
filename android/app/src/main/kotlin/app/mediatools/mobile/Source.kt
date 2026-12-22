package app.mediatools.mobile

import android.content.Context
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.provider.OpenableColumns
import androidx.media3.inspector.MediaExtractorCompat
import java.nio.ByteBuffer

/** A failure the user can be told about. The codes match the website's (assets/i18n, `errors.<code>`). */
class Fail(val code: String, detail: String? = null, cause: Throwable? = null) : Exception(detail ?: code, cause)

class Cancelled : Exception()

fun MediaFormat.int(key: String): Int? = if (containsKey(key)) runCatching { getInteger(key) }.getOrNull() else null
fun MediaFormat.long(key: String): Long? = if (containsKey(key)) runCatching { getLong(key) }.getOrNull() else null
val MediaFormat.mime: String get() = getString(MediaFormat.KEY_MIME) ?: ""

/** Frame rate may be stored as a whole number or a fraction. */
fun MediaFormat.rate(): Float? = if (!containsKey(MediaFormat.KEY_FRAME_RATE)) null else
    runCatching { getInteger(MediaFormat.KEY_FRAME_RATE).toFloat() }.recoverCatching { getFloat(MediaFormat.KEY_FRAME_RATE) }.getOrNull()?.takeIf { it > 0 }

/**
 * Reads the tracks of a media file. Android's own reader is the fastest;
 * Media3's covers what Android can't open, such as AVI.
 */
class Source(context: Context, uri: Uri) : AutoCloseable {
    private var own: MediaExtractor? = null
    private var wide: MediaExtractorCompat? = null
    val tracks: List<MediaFormat>

    init {
        val first = runCatching {
            MediaExtractor().also { e ->
                own = e
                context.contentResolver.openAssetFileDescriptor(uri, "r")!!.use { e.setDataSource(it) }
            }.takeIf { it.trackCount > 0 }
        }.getOrNull()
        if (first == null) {
            own?.release()
            own = null
            wide = try {
                MediaExtractorCompat(context).also { it.setDataSource(uri, 0) }
            } catch (e: Exception) {
                throw Fail("CORRUPT_FILE", "unreadable media", e)
            }
        }
        tracks = (0 until (own?.trackCount ?: wide!!.trackCount)).map { own?.getTrackFormat(it) ?: wide!!.getTrackFormat(it) }
        if (tracks.isEmpty()) throw Fail("CORRUPT_FILE", "no tracks")
    }

    /** First track of a kind, "video/" or "audio/", or -1. */
    fun track(kind: String): Int = tracks.indexOfFirst { it.mime.startsWith(kind) }

    fun select(track: Int) {
        own?.selectTrack(track) ?: wide!!.selectTrack(track)
    }

    fun seek(us: Long) {
        own?.seekTo(us, MediaExtractor.SEEK_TO_PREVIOUS_SYNC) ?: wide!!.seekTo(us, MediaExtractorCompat.SEEK_TO_PREVIOUS_SYNC)
    }

    fun read(buffer: ByteBuffer): Int = own?.readSampleData(buffer, 0) ?: wide!!.readSampleData(buffer, 0)
    fun advance(): Boolean = own?.advance() ?: wide!!.advance()
    val track: Int get() = own?.sampleTrackIndex ?: wide!!.sampleTrackIndex
    val time: Long get() = own?.sampleTime ?: wide!!.sampleTime
    val flags: Int get() = own?.sampleFlags ?: wide!!.sampleFlags
    val size: Long get() = own?.sampleSize ?: wide!!.sampleSize

    override fun close() {
        own?.release()
        wide?.release()
    }
}

/** What is known about a file. Sizes are as displayed, after rotation. */
class Probe(
    val name: String,
    val size: Long,
    val format: String,
    val duration: Double?,
    val video: MediaFormat?,
    val audio: MediaFormat?,
    val videoBitrate: Int?,
    val still: Boolean = false,
    stillWidth: Int = 0,
    stillHeight: Int = 0,
) {
    val rotation = video?.int(MediaFormat.KEY_ROTATION) ?: 0
    private val stored = (video?.shownWidth ?: stillWidth) to (video?.shownHeight ?: stillHeight)
    val width = if (rotation % 180 == 0) stored.first else stored.second
    val height = if (rotation % 180 == 0) stored.second else stored.first
    val fps = video?.rate()
    val hdr = video?.int(MediaFormat.KEY_COLOR_TRANSFER).let { it == MediaFormat.COLOR_TRANSFER_ST2084 || it == MediaFormat.COLOR_TRANSFER_HLG }

    fun toMap(): Map<String, Any?> = mapOf(
        "name" to name, "size" to size, "format" to format, "duration" to duration, "still" to still,
        "bitrate" to duration?.takeIf { it > 0 }?.let { (size * 8 / it).toLong() },
        "width" to width, "height" to height,
        "video" to video?.let {
            mapOf("codec" to codecName(it.mime), "fps" to fps?.toDouble(), "bitrate" to videoBitrate, "rotation" to rotation, "hdr" to hdr)
        },
        "audio" to audio?.let {
            mapOf("codec" to codecName(it.mime), "channels" to it.int(MediaFormat.KEY_CHANNEL_COUNT), "sampleRate" to it.int(MediaFormat.KEY_SAMPLE_RATE), "bitrate" to it.int(MediaFormat.KEY_BIT_RATE))
        },
    )

    companion object {
        /** Cropped width: encoders pad to multiples of 16. Pixels that aren't square are stretched the way players do. */
        private val MediaFormat.shownWidth: Int
            get() {
                val w = crop("crop-left", "crop-right") ?: int(MediaFormat.KEY_WIDTH) ?: 0
                val sw = int(MediaFormat.KEY_PIXEL_ASPECT_RATIO_WIDTH) ?: 1
                val sh = int(MediaFormat.KEY_PIXEL_ASPECT_RATIO_HEIGHT) ?: 1
                return if (sw > 0 && sh > 0 && sw != sh) Math.round(w * sw.toFloat() / sh) else w
            }
        private val MediaFormat.shownHeight: Int get() = crop("crop-top", "crop-bottom") ?: int(MediaFormat.KEY_HEIGHT) ?: 0
        private fun MediaFormat.crop(from: String, to: String): Int? = int(from)?.let { a -> int(to)?.let { b -> b - a + 1 } }

        fun codecName(mime: String): String = when (mime) {
            "video/avc" -> "h264"
            "video/hevc" -> "hevc"
            "video/x-vnd.on2.vp8" -> "vp8"
            "video/x-vnd.on2.vp9" -> "vp9"
            "video/av01" -> "av1"
            "video/mp4v-es" -> "mpeg4"
            "video/3gpp" -> "h263"
            "audio/mp4a-latm" -> "aac"
            "audio/mpeg" -> "mp3"
            "audio/raw" -> "pcm"
            else -> mime.substringAfter('/')
        }

        /** Name and size as the app that owns the file reports them. */
        fun nameAndSize(context: Context, uri: Uri): Pair<String, Long> {
            if (uri.scheme == "file") return java.io.File(uri.path!!).let { it.name to it.length() }
            var name = uri.lastPathSegment ?: "file"
            var size = -1L
            runCatching {
                context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                    if (it.moveToFirst()) {
                        it.getString(0)?.let { n -> name = n }
                        if (!it.isNull(1)) size = it.getLong(1)
                    }
                }
            }
            if (size < 0) size = runCatching { context.contentResolver.openAssetFileDescriptor(uri, "r")!!.use { it.length } }.getOrDefault(0L)
            return name to size
        }

        /** What a file really is, from its first bytes; the name is never trusted. */
        fun sniff(context: Context, uri: Uri): String {
            val b = ByteArray(4096)
            val n = try {
                context.contentResolver.openInputStream(uri)!!.use { s ->
                    var at = 0
                    while (at < b.size) {
                        val r = s.read(b, at, b.size - at)
                        if (r < 0) break
                        at += r
                    }
                    at
                }
            } catch (e: Exception) {
                throw Fail("CORRUPT_FILE", "can't open", e)
            }
            fun text(at: Int, len: Int) = if (at + len <= n) String(b, at, len, Charsets.ISO_8859_1) else ""
            fun u(at: Int) = b[at].toInt() and 0xFF
            return when {
                n < 12 -> throw Fail("CORRUPT_FILE", "too short")
                text(4, 4) == "ftyp" -> when (text(8, 4)) {
                    "qt  " -> "mov"
                    "M4A ", "M4B " -> "m4a"
                    "heic", "heix", "mif1", "msf1", "hevc", "avif" -> "heic"
                    else -> if (text(8, 3) == "3gp") "3gp" else "mp4"
                }
                text(4, 4) in setOf("moov", "mdat", "wide", "free") -> "mov"
                u(0) == 0x1A && u(1) == 0x45 && u(2) == 0xDF && u(3) == 0xA3 -> if (text(0, minOf(n, 64)).contains("webm")) "webm" else "mkv"
                text(0, 4) == "RIFF" -> when (text(8, 4)) {
                    "WAVE" -> "wav"
                    "AVI " -> "avi"
                    "WEBP" -> "webp"
                    else -> throw Fail("UNSUPPORTED_FORMAT")
                }
                text(0, 3) == "ID3" -> "mp3"
                text(0, 4) == "fLaC" -> "flac"
                text(0, 4) == "OggS" -> if (text(0, minOf(n, 64)).contains("OpusHead")) "opus" else "ogg"
                text(0, 4) == "GIF8" -> "gif"
                u(0) == 0xFF && u(1) == 0xD8 -> "jpg"
                u(0) == 0x89 && text(1, 3) == "PNG" -> "png"
                u(0) == 0xFF && (u(1) and 0xF6) == 0xF0 -> "aac"
                u(0) == 0xFF && (u(1) and 0xE0) == 0xE0 -> "mp3"
                else -> throw Fail("UNSUPPORTED_FORMAT")
            }
        }

        private val PICTURES = setOf("jpg", "png", "webp", "heic")

        fun of(context: Context, uri: Uri): Probe {
            val (name, size) = nameAndSize(context, uri)
            var format = sniff(context, uri)
            if (format in PICTURES) {
                val (w, h) = Pictures.size(context, uri)
                return Probe(name, size, format, null, null, null, null, true, w, h)
            }
            if (format == "gif") {
                val movie = GifFrames.open(context, uri)
                return Probe(name, size, format, movie.duration() / 1000.0, null, null, null, movie.duration() <= 0, movie.width(), movie.height())
            }
            Source(context, uri).use { s ->
                val video = s.tracks.firstOrNull { it.mime.startsWith("video/") }
                val audio = s.tracks.firstOrNull { it.mime.startsWith("audio/") }
                if (video == null && audio == null) throw Fail("CORRUPT_FILE", "no media tracks")
                if (video == null && format in setOf("mp4", "mov", "3gp")) format = "m4a"
                var us = s.tracks.mapNotNull { it.long(MediaFormat.KEY_DURATION) }.maxOrNull() ?: 0L
                if (us <= 0) us = lastTimestamp(context, uri)
                val seconds = us / 1e6
                val audioRate = audio?.int(MediaFormat.KEY_BIT_RATE) ?: 128_000
                val videoRate = video?.let { it.int(MediaFormat.KEY_BIT_RATE) ?: if (seconds > 0) (size * 8 / seconds - (if (audio != null) audioRate else 0)).toInt().coerceAtLeast(100_000) else null }
                if (video != null && video.rate() == null) countRate(context, uri)?.let { video.setInteger(MediaFormat.KEY_FRAME_RATE, it) }
                return Probe(name, size, format, seconds.takeIf { it > 0 }, video, audio, videoRate)
            }
        }

        /** Some files don't say how long they are: the last sample does. */
        private fun lastTimestamp(context: Context, uri: Uri): Long = Source(context, uri).use { s ->
            s.select(0)
            var last = 0L
            while (s.time >= 0) {
                last = maxOf(last, s.time)
                if (!s.advance()) break
            }
            last
        }

        private fun countRate(context: Context, uri: Uri): Int? = Source(context, uri).use { s ->
            val track = s.track("video/")
            if (track < 0) return null
            s.select(track)
            var n = 0
            var low = Long.MAX_VALUE
            var high = 0L
            while (n < 60 && s.time >= 0) {
                low = minOf(low, s.time)
                high = maxOf(high, s.time)
                n++
                if (!s.advance()) break
            }
            if (n > 2 && high > low) Math.round((n - 1) * 1e6 / (high - low)).toInt().coerceIn(1, 240) else null
        }

        fun canDecode(format: MediaFormat): Boolean {
            val plain = MediaFormat(format).apply { setString(MediaFormat.KEY_FRAME_RATE, null) }
            return runCatching { MediaCodecList(MediaCodecList.REGULAR_CODECS).findDecoderForFormat(plain) != null }.getOrDefault(true)
        }
    }
}
