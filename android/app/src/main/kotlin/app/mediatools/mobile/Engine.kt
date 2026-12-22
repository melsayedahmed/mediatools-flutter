package app.mediatools.mobile

import android.content.Context
import android.net.Uri
import android.os.StatFs
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.util.MediaFormatUtil
import androidx.media3.muxer.BufferInfo
import androidx.media3.muxer.OggMuxer
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.min

/** Runs the tools, one at a time, and tells the app how they are doing. */
class Engine(private val context: Context, private val emit: (Map<String, Any?>) -> Unit) {
    private val line = Executors.newSingleThreadExecutor { Thread(it, "engine") }
    private val jobs = ConcurrentHashMap<String, Job>()
    private val work = File(context.cacheDir, "work").apply { deleteRecursively() }
    val stickers = StickerStore(context)

    init {
        // Leftovers of stickers that were never added.
        line.execute { stickers.drafts.listFiles()?.forEach { it.deleteRecursively() } }
    }

    fun cancel(id: String) {
        jobs[id]?.cancelled = true
    }

    /** [what] returns the finished files. */
    fun start(id: String, what: (Job, File) -> List<Map<String, Any?>>) {
        val job = Job(id) { emit(mapOf("type" to "job", "id" to id, "progress" to it.toDouble())) }
        jobs[id] = job
        line.execute {
            val dir = File(work, id).apply { mkdirs() }
            val end = try {
                job.check()
                mapOf("files" to what(job, dir))
            } catch (e: Cancelled) {
                mapOf("cancelled" to true)
            } catch (e: Throwable) {
                if (job.cancelled) mapOf("cancelled" to true) else {
                    Log.w("MediaTools", "job failed", e)
                    val code = (e as? Fail)?.code ?: if (isFull(e)) "STORAGE_FULL" else if (e is OutOfMemoryError) "OPERATION_NOT_SUPPORTED" else "PROCESSING_FAILED"
                    mapOf("error" to if (code == "PROCESSING_FAILED" && isFull(e)) "STORAGE_FULL" else code)
                }
            } finally {
                jobs.remove(id)
                dir.deleteRecursively()
            }
            emit(mapOf("type" to "job", "id" to id) + end)
        }
    }

    fun run(id: String, tool: String, uris: List<String>, options: Map<String, Any?>, name: String?) = start(id) { job, dir ->
        val clips = uris.map { Uri.parse(it) }.map { Clip(it, Probe.of(context, it)) }
        val o = Options(options)
        val stem = name?.ifBlank { null } ?: clips[0].probe.name.substringBeforeLast('.')
        val need = clips.sumOf { it.probe.size }
        if (StatFs(work.path).availableBytes < need / 2 + 50_000_000) throw Fail("STORAGE_FULL")

        if (tool == "sticker-maker") {
            val home = File(stickers.drafts, id).apply { mkdirs() }
            val s = Pictures.sticker(context, clips[0], o, home, job)
            return@start listOf(mapOf("sticker" to s.picture.path, "sound" to s.sound?.path, "moving" to s.moving, "size" to s.picture.length(), "name" to stem, "kind" to "sticker"))
        }

        val out = File(dir, "out")
        // Saving to the gallery is quick, but not nothing.
        val extension = process(tool, clips, o, out, dir, job.part(0f, 0.98f))
        job.check()
        listOf(Gallery.save(context, out, stem, extension))
    }

    /** Run one tool into [out]; returns the kind of file it wrote. */
    internal fun process(tool: String, clips: List<Clip>, o: Options, out: File, dir: File, job: Job): String {
        val clip = clips[0]
        val p = clip.probe
        return when (tool) {
            "video-editor" -> Video.edit(context, clips, o, out, job)
            "video-compressor" -> Video.compress(context, clip, o, out, job)
            "video-converter" -> if (o.text("format") == "gif") {
                val target = o.text("resolution").toIntOrNull()
                val width = if (target == null) min(p.width, 480) else Video.shortSide(p.width, p.height, target).first
                Pictures.gif(context, clip, 0.0, Double.MAX_VALUE, o.text("fps").toDoubleOrNull() ?: 12.0, width, true, out, job)
                "gif"
            } else Video.convert(context, clip, o, out, job)
            "video-to-audio", "audio-converter" -> o.text("format").also { f ->
                val channels = when (o.text("channels")) {
                    "mono" -> 1
                    "stereo" -> 2
                    else -> null
                }
                Audio.run(context, clip.uri, AudioSpec(f, if (f == "wav" || f == "flac") 0 else o.number("bitrate").toInt(), o.text("sampleRate").toIntOrNull(), channels), out, job)
            }
            "audio-extractor" -> extract(clip, out, job)
            "noise-reduction" -> filter(clip, out, dir, job) { f, k ->
                val depth = when (o.text("strength")) {
                    "light" -> 8f
                    "strong" -> 25f
                    else -> 15f
                }
                AudioSpec(f, k, highpass = o.on("highpass"), denoiseDb = depth)
            }
            "volume-booster" -> filter(clip, out, dir, job) { f, k ->
                if (o.text("mode") == "normalize") AudioSpec(f, k, loudness = -16.0) else AudioSpec(f, k, gainDb = o.number("gain").toFloat(), limiter = o.on("limiter"))
            }
            "thumbnail-extractor" -> Pictures.thumbnail(context, clip, o, out, job)
            "gif-maker" -> {
                Pictures.gif(context, clip, o.number("start"), o.number("duration"), o.number("fps"), o.number("width").toInt(), o.on("loop"), out, job)
                "gif"
            }
            else -> throw Fail("OPERATION_NOT_SUPPORTED", tool)
        }
    }

    /** Change the sound; a video's picture is copied untouched. */
    private fun filter(clip: Clip, out: File, dir: File, job: Job, spec: (format: String, kbps: Int) -> AudioSpec): String {
        val p = clip.probe
        if (p.audio == null) throw Fail("NO_AUDIO_TRACK")
        if (p.video == null) {
            val format = when (p.format) {
                "mp3", "wav", "m4a", "aac", "flac", "ogg" -> p.format
                "opus" -> "ogg"
                else -> "m4a"
            }
            val rate = p.audio.int(android.media.MediaFormat.KEY_BIT_RATE) ?: p.duration?.let { (p.size * 8 / it).toInt() } ?: 192_000
            Audio.run(context, clip.uri, spec(format, (rate / 1000).coerceIn(128, 320)), out, job)
            return format
        }
        val container = Video.container("original", listOf(clip)).let { if (Copy.fits(it, p.video, null)) it else if (Copy.fits("webm", p.video, null)) "webm" else throw Fail("OPERATION_NOT_SUPPORTED", "can't keep ${p.video.mime}") }
        val sound = File(dir, "sound")
        Audio.run(context, clip.uri, spec(if (container == "webm") "opus" else "m4a", 192), sound, job.part(0f, 0.85f))
        Copy.run(context, listOf(Copy.Part(clip.uri, "video/"), Copy.Part(Uri.fromFile(sound), "audio/")), out, container, job = job.part(0.85f, 1f))
        return container
    }

    /** Take the sound out exactly as it is, where a file of its own can hold it. */
    private fun extract(clip: Clip, out: File, job: Job): String {
        val audio = clip.probe.audio ?: throw Fail("NO_AUDIO_TRACK")
        when (audio.mime) {
            "audio/mp4a-latm" -> {
                Copy.run(context, listOf(Copy.Part(clip.uri, "audio/")), out, "mp4", job = job)
                return "m4a"
            }
            "audio/mpeg", "audio/opus", "audio/vorbis" -> {
                val total = ((clip.probe.duration ?: 0.0) * 1e6).coerceAtLeast(1.0)
                Source(context, clip.uri).use { s ->
                    s.select(s.track("audio/"))
                    FileOutputStream(out).use { file ->
                        val ogg = if (audio.mime == "audio/mpeg") null else OggMuxer.Builder(file.channel).build().also { it.addTrack(MediaFormatUtil.createFormatFromMediaFormat(audio)) }
                        val b = Native.buffer(1 shl 18)
                        while (true) {
                            job.check()
                            b.clear()
                            val n = s.read(b)
                            if (n < 0) break
                            b.position(0).limit(n)
                            if (ogg == null) file.channel.write(b) else ogg.writeSampleData(0, b, BufferInfo(s.time, n, C.BUFFER_FLAG_KEY_FRAME))
                            job.progress((s.time / total).toFloat())
                            if (!s.advance()) break
                        }
                        ogg?.close()
                    }
                }
                return if (ogg(audio.mime)) (if (audio.mime == "audio/opus") "opus" else "ogg") else "mp3"
            }
            else -> {
                val format = if (audio.mime == "audio/raw") "wav" else "flac"
                Audio.run(context, clip.uri, AudioSpec(format, 0), out, job)
                return format
            }
        }
    }

    private fun ogg(mime: String) = mime != "audio/mpeg"

    companion object {
        fun isFull(e: Throwable?): Boolean = generateSequence(e) { it.cause }.take(8).any { (it as? ErrnoException)?.errno == OsConstants.ENOSPC || it.message?.contains("ENOSPC") == true }
    }
}
