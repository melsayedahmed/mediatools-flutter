package app.mediatools.mobile

import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.Metadata
import androidx.media3.common.util.MediaFormatUtil
import androidx.media3.container.Mp4OrientationData
import androidx.media3.muxer.BufferInfo
import androidx.media3.muxer.Mp4Muxer
import androidx.media3.muxer.Muxer
import androidx.media3.muxer.SeekableMuxerOutput
import androidx.media3.muxer.WebmMuxer
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Moves tracks between files as they are: instant, and no quality is lost. */
object Copy {
    private val MP4_VIDEO = setOf("video/avc", "video/hevc", "video/av01", "video/mp4v-es", "video/3gpp", "video/x-vnd.on2.vp9")
    private val MP4_AUDIO = setOf("audio/mp4a-latm", "audio/3gpp", "audio/amr-wb", "audio/opus", "audio/vorbis")
    private val WEBM_VIDEO = setOf("video/x-vnd.on2.vp8", "video/x-vnd.on2.vp9")
    private val WEBM_AUDIO = setOf("audio/opus", "audio/vorbis")

    fun fits(container: String, video: MediaFormat?, audio: MediaFormat?): Boolean {
        val (v, a) = if (container == "webm") WEBM_VIDEO to WEBM_AUDIO else MP4_VIDEO to MP4_AUDIO
        return (video == null || video.mime in v) && (audio == null || audio.mime in a)
    }

    class Part(val uri: Uri, val kind: String)

    /**
     * Write the given tracks between [fromUs] and [toUs] to one file. A video
     * can only start at a full picture, so it starts at the one before [fromUs].
     */
    fun run(context: Context, parts: List<Part>, out: File, container: String, fromUs: Long = 0, toUs: Long = Long.MAX_VALUE, job: Job) {
        val sources = parts.map { p -> Source(context, p.uri).also { it.select(it.track(p.kind).also { t -> if (t < 0) throw Fail(if (p.kind == "video/") "NO_VIDEO_TRACK" else "NO_AUDIO_TRACK") }) } }
        var muxer: Muxer? = null
        try {
            val output = SeekableMuxerOutput.of(out.path)
            muxer = if (container == "webm") Webm(WebmMuxer.Builder(output).build()) else Mp4Muxer.Builder(output).build()
            val ids = sources.mapIndexed { i, s ->
                val f = s.tracks[s.track(parts[i].kind)]
                val rotation = f.int(MediaFormat.KEY_ROTATION) ?: 0
                if (rotation != 0 && container != "webm") muxer.addMetadataEntry(Mp4OrientationData(rotation))
                muxer.addTrack(MediaFormatUtil.createFormatFromMediaFormat(f))
            }
            var start = fromUs
            val video = parts.indexOfFirst { it.kind == "video/" }
            if (fromUs > 0) {
                sources.forEach { it.seek(fromUs) }
                if (video >= 0) start = maxOf(0, sources[video].time)
            }
            val total = (minOf(toUs, sources.maxOf { s -> s.tracks.maxOf { it.long(MediaFormat.KEY_DURATION) ?: 0 } }) - start).coerceAtLeast(1)
            var buffer = Native.buffer(1 shl 20)
            val live = sources.indices.toMutableSet()
            while (live.isNotEmpty()) {
                job.check()
                // Interleave: always the track that is furthest behind.
                val i = live.minBy { sources[it].time }
                val s = sources[i]
                val time = s.time
                // Sound often starts just before zero: only a missing sample means the end.
                if (s.size < 0 || time >= toUs) {
                    live -= i
                    continue
                }
                if (time < start) {
                    if (!s.advance()) live -= i
                    continue
                }
                if (s.size > buffer.capacity()) buffer = Native.buffer(s.size.toInt() + 1024)
                buffer.clear()
                val n = s.read(buffer)
                if (n < 0) {
                    live -= i
                    continue
                }
                buffer.position(0).limit(n)
                val key = parts[i].kind == "audio/" || s.flags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                muxer.writeSampleData(ids[i], buffer, BufferInfo(time - start, n, if (key) C.BUFFER_FLAG_KEY_FRAME else 0))
                job.progress((time - start).toFloat() / total)
                if (!s.advance()) live -= i
            }
            muxer.close()
            muxer = null
        } finally {
            runCatching { muxer?.close() }
            sources.forEach { it.close() }
        }
        if (container == "mov") asQuickTime(out)
    }

    /**
     * Media3's WebM writer insists on a language, which most files don't name, writes
     * an unset sample size as a number no other program can read, and keeps an Opus
     * header in the form Android's encoder gives it.
     */
    class Webm(private val inner: Muxer) : Muxer {
        override fun addTrack(format: Format): Int = inner.addTrack(
            format.buildUpon().setLanguage(format.language ?: C.LANGUAGE_UNDETERMINED).setPcmEncoding(C.ENCODING_INVALID)
                .setInitializationData(format.initializationData.map(::opusHead)).build(),
        )

        /** Android's encoder wraps the Opus header with its own: "AOPUSHDR", the size, the header, then timings. WebM holds the header alone. */
        private fun opusHead(data: ByteArray): ByteArray {
            if (data.size < 16 || String(data, 0, 8, Charsets.ISO_8859_1) != "AOPUSHDR") return data
            val size = ByteBuffer.wrap(data, 8, 8).order(ByteOrder.nativeOrder()).long
            return if (size in 1..data.size - 16L) data.copyOfRange(16, 16 + size.toInt()) else data
        }

        override fun writeSampleData(trackId: Int, byteBuffer: ByteBuffer, bufferInfo: BufferInfo) = inner.writeSampleData(trackId, byteBuffer, bufferInfo)

        // WebM has no place for dates and the like. Losing a rotation would turn the picture over, though.
        override fun addMetadataEntry(metadataEntry: Metadata.Entry) {
            if (metadataEntry is Mp4OrientationData && metadataEntry.orientation != 0) inner.addMetadataEntry(metadataEntry)
        }

        override fun close() = inner.close()
    }

    /** MOV and MP4 share their structure; the first box says which one it is. */
    fun asQuickTime(file: File) {
        RandomAccessFile(file, "rw").use { f ->
            val size = f.readInt()
            val type = ByteArray(4).also { f.readFully(it) }
            if (String(type, Charsets.ISO_8859_1) != "ftyp" || size < 16) return
            val brand = "qt  ".toByteArray()
            f.write(brand)
            f.skipBytes(4)
            repeat((size - 16) / 4) { f.write(brand) }
        }
    }
}
