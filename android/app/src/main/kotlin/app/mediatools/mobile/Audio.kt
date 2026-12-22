package app.mediatools.mobile

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** What to do to the sound and how to write it. */
class AudioSpec(
    val format: String,
    val kbps: Int = 192,
    val rate: Int? = null,
    val channels: Int? = null,
    val gainDb: Float = 0f,
    val limiter: Boolean = false,
    val highpass: Boolean = false,
    val denoiseDb: Float = 0f,
    /** Bring the loudness to this level (LUFS). Reads the file twice. */
    val loudness: Double? = null,
    val fromUs: Long = 0,
    val toUs: Long = Long.MAX_VALUE,
)

object Audio {
    fun run(context: Context, uri: Uri, spec: AudioSpec, out: File, job: Job) {
        var gain = spec.gainDb
        var share = 0f
        if (spec.loudness != null) {
            share = 0.4f
            var h = 0L
            var channels = 0
            decode(context, uri, spec.fromUs, spec.toUs, job.part(0f, share)) { pcm, bytes, rate, ch ->
                if (h == 0L) {
                    h = Native.loudOpen(rate, ch)
                    channels = ch
                }
                Native.loudWrite(h, pcm, 0, bytes / 2 / channels)
            }
            if (h == 0L) throw Fail("CORRUPT_FILE", "no sound decoded")
            val (lufs, _) = Native.loudClose(h)
            gain = if (lufs <= -70) 0f else (spec.loudness - lufs).toFloat().coerceIn(-30f, 30f)
        }

        var chain = 0L
        var sink: Sink? = null
        val moved = Native.buffer(1 shl 16)
        try {
            fun drain() {
                while (true) {
                    val n = Native.chainRead(chain, moved, moved.capacity())
                    if (n <= 0) break
                    moved.position(0).limit(n)
                    sink!!.write(moved, n)
                    moved.clear()
                }
            }
            decode(context, uri, spec.fromUs, spec.toUs, job.part(share, 1f)) { pcm, bytes, rate, ch ->
                if (chain == 0L) {
                    val outCh = (spec.channels ?: ch).coerceIn(1, if (spec.format == "wav" || spec.format == "flac") 8 else 2)
                    val outRate = Sink.rateFor(spec.format, spec.rate ?: rate)
                    chain = Native.chainOpen(rate, ch, outRate, outCh, gain, spec.limiter || spec.loudness != null, spec.highpass, spec.denoiseDb)
                    sink = Sink.open(spec.format, out, outRate, outCh, spec.kbps)
                }
                Native.chainWrite(chain, pcm, 0, bytes / 2 / ch)
                drain()
            }
            if (chain == 0L) throw Fail("CORRUPT_FILE", "no sound decoded")
            Native.chainFinish(chain)
            drain()
            sink!!.finish()
        } finally {
            if (chain != 0L) Native.chainClose(chain)
            sink?.close()
        }
    }

    /** Decode the first sound track to interleaved 16-bit samples. */
    fun decode(context: Context, uri: Uri, fromUs: Long, toUs: Long, job: Job, each: (pcm: ByteBuffer, bytes: Int, rate: Int, channels: Int) -> Unit) {
        Source(context, uri).use { source ->
            val track = source.track("audio/")
            if (track < 0) throw Fail("NO_AUDIO_TRACK")
            val format = source.tracks[track]
            source.select(track)
            if (fromUs > 0) source.seek(fromUs)
            val total = (minOf(toUs, format.long(MediaFormat.KEY_DURATION) ?: Long.MAX_VALUE) - fromUs).coerceAtLeast(1)
            val codec = try {
                MediaCodec.createDecoderByType(format.mime).also { it.configure(format, null, null, 0) }
            } catch (e: Exception) {
                throw Fail("UNSUPPORTED_FORMAT", "no decoder for ${format.mime}", e)
            }
            try {
                codec.start()
                val info = MediaCodec.BufferInfo()
                var rate = format.int(MediaFormat.KEY_SAMPLE_RATE) ?: 44100
                var channels = format.int(MediaFormat.KEY_CHANNEL_COUNT) ?: 2
                var encoding = AudioFormat.ENCODING_PCM_16BIT
                var pcm = Native.buffer(1 shl 16)
                var fed = false
                while (true) {
                    job.check()
                    if (!fed) {
                        val i = codec.dequeueInputBuffer(2_000)
                        if (i >= 0) {
                            val b = codec.getInputBuffer(i)!!
                            val n = if (source.time in 0 until toUs || source.time < 0 && source.size > 0) source.read(b) else -1
                            if (n < 0) {
                                codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                fed = true
                            } else {
                                codec.queueInputBuffer(i, 0, n, source.time, 0)
                                source.advance()
                            }
                        }
                    }
                    val o = codec.dequeueOutputBuffer(info, 2_000)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val f = codec.outputFormat
                        rate = f.int(MediaFormat.KEY_SAMPLE_RATE) ?: rate
                        channels = f.int(MediaFormat.KEY_CHANNEL_COUNT) ?: channels
                        encoding = f.int(MediaFormat.KEY_PCM_ENCODING) ?: AudioFormat.ENCODING_PCM_16BIT
                    } else if (o >= 0) {
                        if (info.size > 0) {
                            val b = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                            b.position(info.offset).limit(info.offset + info.size)
                            // Cut to the exact range: the first and last pieces only partly belong.
                            val width = bytesPer(encoding) * channels
                            val frames = info.size / width
                            val skip = ((fromUs - info.presentationTimeUs) * rate / 1_000_000).coerceIn(0, frames.toLong()).toInt()
                            val keep = if (toUs == Long.MAX_VALUE) frames else ((toUs - info.presentationTimeUs) * rate / 1_000_000).coerceIn(0, frames.toLong()).toInt()
                            if (keep > skip) {
                                b.limit(info.offset + keep * width).position(info.offset + skip * width)
                                val need = (keep - skip) * channels * 2
                                if (pcm.capacity() < need) pcm = Native.buffer(need)
                                pcm.clear()
                                to16(b, encoding, pcm)
                                pcm.flip()
                                each(pcm, pcm.limit(), rate, channels)
                            }
                            job.progress((info.presentationTimeUs - fromUs).toFloat() / total)
                        }
                        codec.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                }
            } catch (e: MediaCodec.CodecException) {
                throw Fail("CORRUPT_FILE", "sound decoding failed", e)
            } finally {
                runCatching { codec.stop() }
                codec.release()
            }
        }
    }

    private fun bytesPer(encoding: Int) = when (encoding) {
        AudioFormat.ENCODING_PCM_8BIT -> 1
        AudioFormat.ENCODING_PCM_FLOAT, 22 /* 32-bit */ -> 4
        21 /* 24-bit packed */ -> 3
        else -> 2
    }

    private fun to16(from: ByteBuffer, encoding: Int, to: ByteBuffer) {
        when (encoding) {
            AudioFormat.ENCODING_PCM_8BIT -> while (from.hasRemaining()) to.putShort((((from.get().toInt() and 0xFF) - 128) shl 8).toShort())
            AudioFormat.ENCODING_PCM_FLOAT -> while (from.remaining() >= 4) to.putShort((from.float * 32767f).coerceIn(-32768f, 32767f).toInt().toShort())
            22 -> while (from.remaining() >= 4) to.putShort((from.int shr 16).toShort())
            21 -> while (from.remaining() >= 3) {
                from.get()
                to.putShort(from.short)
            }
            else -> to.put(from)
        }
    }
}

/** Writes 16-bit samples to a file in one format. */
abstract class Sink : AutoCloseable {
    abstract fun write(pcm: ByteBuffer, bytes: Int)
    abstract fun finish()

    companion object {
        private val AAC_RATES = intArrayOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000)

        /** The closest rate the format can hold, never lower than needed. */
        fun rateFor(format: String, rate: Int): Int = when (format) {
            "wav" -> rate
            "flac" -> rate.coerceAtMost(192_000)
            "ogg", "opus" -> 48_000
            else -> AAC_RATES.firstOrNull { it >= rate } ?: 48_000
        }

        fun open(format: String, out: File, rate: Int, channels: Int, kbps: Int): Sink = when (format) {
            "wav" -> WavSink(out, rate, channels)
            "mp3" -> Mp3Sink(out, rate, channels, kbps)
            "aac" -> CodecSink(out, "audio/mp4a-latm", rate, channels, kbps, CodecSink.Wrap.ADTS)
            "m4a" -> CodecSink(out, "audio/mp4a-latm", rate, channels, kbps, CodecSink.Wrap.MP4)
            "ogg", "opus" -> CodecSink(out, "audio/opus", rate, channels, kbps.coerceAtMost(256), CodecSink.Wrap.OGG)
            "flac" -> CodecSink(out, "audio/flac", rate, channels, 0, CodecSink.Wrap.FLAC)
            else -> throw Fail("INVALID_OPTIONS", "audio format $format")
        }
    }
}

private class WavSink(out: File, private val rate: Int, private val channels: Int) : Sink() {
    private val file = RandomAccessFile(out, "rw").apply { setLength(0); write(ByteArray(44)) }
    private var bytes = 0L

    override fun write(pcm: ByteBuffer, bytes: Int) {
        this.bytes += file.channel.write(pcm)
    }

    override fun finish() {
        val size = bytes.coerceAtMost(0xFFFFFFFFL - 36)
        val h = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        h.put("RIFF".toByteArray()).putInt((size + 36).toInt()).put("WAVEfmt ".toByteArray()).putInt(16)
        h.putShort(1).putShort(channels.toShort()).putInt(rate).putInt(rate * channels * 2).putShort((channels * 2).toShort()).putShort(16)
        h.put("data".toByteArray()).putInt(size.toInt())
        file.seek(0)
        file.write(h.array())
    }

    override fun close() = file.close()
}

private class Mp3Sink(out: File, rate: Int, private val channels: Int, kbps: Int) : Sink() {
    private val file = RandomAccessFile(out, "rw").apply { setLength(0) }
    private var lame = Native.mp3Open(rate, channels, kbps).also { if (it == 0L) throw Fail("PROCESSING_FAILED", "MP3 encoder refused $rate Hz") }
    private val coded = Native.buffer(1 shl 17)

    private fun put(n: Int) {
        if (n < 0) throw Fail("PROCESSING_FAILED", "MP3 encoder error $n")
        if (n > 0) {
            coded.position(0).limit(n)
            file.channel.write(coded)
            coded.clear()
        }
    }

    override fun write(pcm: ByteBuffer, bytes: Int) = put(Native.mp3Encode(lame, pcm, bytes / 2 / channels, coded, coded.capacity()))

    override fun finish() {
        put(Native.mp3Flush(lame, coded, coded.capacity()))
        file.seek(0)
        put(Native.mp3Tag(lame, coded, coded.capacity()))
    }

    override fun close() {
        if (lame != 0L) Native.mp3Close(lame)
        lame = 0
        file.close()
    }
}

/** AAC, Opus and FLAC, through the phone's own encoders. */
private class CodecSink(out: File, mime: String, private val rate: Int, private val channels: Int, kbps: Int, private val wrap: Wrap) : Sink() {
    enum class Wrap { MP4, OGG, ADTS, FLAC }

    private val codec: MediaCodec
    private val info = MediaCodec.BufferInfo()
    private var muxer: MediaMuxer? = null
    private var file: RandomAccessFile? = null
    private var track = -1
    private var frames = 0L
    private var lastUs = -1L

    init {
        val f = MediaFormat.createAudioFormat(mime, rate, channels)
        if (mime == "audio/mp4a-latm") f.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        if (mime == "audio/flac") f.setInteger(MediaFormat.KEY_FLAC_COMPRESSION_LEVEL, 5)
        f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 1 shl 16)
        codec = try {
            MediaCodec.createEncoderByType(mime).also {
                // Low sample rates can't use high bitrates; the encoder knows its own limits.
                val range = it.codecInfo.getCapabilitiesForType(mime).audioCapabilities?.bitrateRange
                val top = if (mime == "audio/mp4a-latm") minOf(kbps * 1000, rate * channels * 6) else kbps * 1000
                f.setInteger(MediaFormat.KEY_BIT_RATE, if (kbps == 0) rate * channels * 16 else range?.clamp(top) ?: top)
                it.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            }
        } catch (e: Exception) {
            throw Fail("OPERATION_NOT_SUPPORTED", "no $mime encoder", e)
        }
        when (wrap) {
            Wrap.MP4 -> muxer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            Wrap.OGG -> muxer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_OGG)
            else -> file = RandomAccessFile(out, "rw").apply { setLength(0) }
        }
        codec.start()
    }

    override fun write(pcm: ByteBuffer, bytes: Int) {
        while (pcm.hasRemaining()) {
            val i = codec.dequeueInputBuffer(5_000)
            if (i >= 0) {
                val b = codec.getInputBuffer(i)!!
                val n = minOf(b.capacity(), pcm.remaining()) / (channels * 2) * (channels * 2)
                val end = pcm.limit()
                pcm.limit(pcm.position() + n)
                b.clear()
                b.put(pcm)
                pcm.limit(end)
                codec.queueInputBuffer(i, 0, n, frames * 1_000_000 / rate, 0)
                frames += n / (channels * 2)
            }
            drain(false)
        }
    }

    override fun finish() {
        while (true) {
            val i = codec.dequeueInputBuffer(5_000)
            if (i >= 0) {
                codec.queueInputBuffer(i, 0, 0, frames * 1_000_000 / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                break
            }
            drain(false)
        }
        drain(true)
        muxer?.stop()
        if (wrap == Wrap.FLAC) flacLength()
    }

    private fun drain(end: Boolean) {
        while (true) {
            val o = codec.dequeueOutputBuffer(info, if (end) 10_000 else 0)
            if (o == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (end) continue else return
            }
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                muxer?.let {
                    track = it.addTrack(codec.outputFormat)
                    it.start()
                }
                if (wrap == Wrap.FLAC) codec.outputFormat.getByteBuffer("csd-0")?.let { file!!.channel.write(it) }
                continue
            }
            if (o < 0) continue
            val b = codec.getOutputBuffer(o)!!
            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                b.position(info.offset).limit(info.offset + info.size)
                val m = muxer
                if (m != null) {
                    if (info.presentationTimeUs <= lastUs) info.presentationTimeUs = lastUs + 1
                    lastUs = info.presentationTimeUs
                    m.writeSampleData(track, b, info)
                } else {
                    if (wrap == Wrap.ADTS) file!!.write(adts(info.size))
                    file!!.channel.write(b)
                }
            }
            codec.releaseOutputBuffer(o, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
        }
    }

    private fun adts(size: Int): ByteArray {
        val index = intArrayOf(96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000).indexOf(rate)
        val n = size + 7
        return byteArrayOf(
            0xFF.toByte(), 0xF1.toByte(), ((1 shl 6) or (index shl 2) or (channels shr 2)).toByte(),
            ((channels and 3 shl 6) or (n shr 11)).toByte(), (n shr 3).toByte(), ((n and 7 shl 5) or 0x1F).toByte(), 0xFC.toByte(),
        )
    }

    /** The header is written before the length is known; players need it for the seek bar. */
    private fun flacLength() {
        val f = file ?: return
        f.seek(0)
        val head = ByteArray(42)
        if (f.read(head) < 42 || String(head, 0, 4) != "fLaC") return
        // 36 bits at bit 108 of the first block, after the 8 bytes of marker and block header.
        head[21] = ((head[21].toInt() and 0xF0) or (frames shr 32 and 0xF).toInt()).toByte()
        for (i in 0..3) head[22 + i] = (frames shr (24 - 8 * i)).toByte()
        f.seek(0)
        f.write(head)
    }

    override fun close() {
        runCatching { codec.stop() }
        codec.release()
        runCatching { muxer?.release() }
        file?.close()
    }
}
