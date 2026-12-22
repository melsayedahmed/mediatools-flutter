package app.mediatools.mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Shader
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.math.sqrt

/** GIFs, thumbnails and stickers. */
object Pictures {
    fun size(context: Context, uri: Uri): Pair<Int, Int> {
        var found = 0 to 0
        try {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { d, info, _ ->
                found = info.size.width to info.size.height
                d.setTargetSize(1, 1)
                d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }.recycle()
        } catch (e: Exception) {
            throw Fail("CORRUPT_FILE", "unreadable picture", e)
        }
        return found
    }

    /** Load a picture no bigger than needed; upright, whatever way the phone was held. */
    fun load(context: Context, uri: Uri, atLeast: Int): Bitmap = try {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { d, info, _ ->
            val shrink = min(info.size.width, info.size.height).toFloat() / atLeast
            if (shrink > 1) d.setTargetSize(max(1, (info.size.width / shrink).roundToInt()), max(1, (info.size.height / shrink).roundToInt()))
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
    } catch (e: Exception) {
        throw Fail("CORRUPT_FILE", "unreadable picture", e)
    }

    /** Draw a picture into a transparent square, whole or filling it, with its corners cut. */
    fun frame(picture: Bitmap, size: Int, look: Look): Bitmap {
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        val scale = if (look.fill) size.toFloat() / min(picture.width, picture.height) else size.toFloat() / max(picture.width, picture.height)
        val m = Matrix().apply {
            setScale(scale, scale)
            postTranslate((size - picture.width * scale) / 2, (size - picture.height * scale) / 2)
        }
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        if (!look.fill || look.shape == "square") {
            c.drawBitmap(picture, m, paint)
            return out
        }
        paint.shader = BitmapShader(picture, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(m) }
        val r = if (look.shape == "circle") size / 2f else size * 72f / 512
        c.drawRoundRect(0f, 0f, size.toFloat(), size.toFloat(), r, r, paint)
        return out
    }

    private fun save(picture: Bitmap, format: String, out: File) = out.outputStream().buffered().use {
        @Suppress("DEPRECATION")
        val how = when (format) {
            "png" -> Bitmap.CompressFormat.PNG
            "webp" -> if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else Bitmap.CompressFormat.WEBP
            else -> Bitmap.CompressFormat.JPEG
        }
        if (!picture.compress(how, if (format == "webp") 90 else 93, it)) throw Fail("PROCESSING_FAILED", "can't write $format")
    }

    // ── Thumbnails ──────────────────────────────────────────────────────

    fun thumbnail(context: Context, clip: Clip, o: Options, out: File, job: Job): String {
        val format = o.text("format")
        val length = clip.probe.duration ?: throw Fail("CORRUPT_FILE", "unknown duration")
        if (o.text("mode") == "grid") {
            val n = o.number("grid").toInt()
            val side = sqrt(n.toDouble()).roundToInt()
            val w = 480
            val h = max(2, (480f * clip.probe.height / clip.probe.width / 2).roundToInt() * 2)
            val sheet = Bitmap.createBitmap(side * w + (side + 1) * 4, side * h + (side + 1) * 4, Bitmap.Config.ARGB_8888)
            val c = Canvas(sheet).apply { drawColor(Color.BLACK) }
            val one = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            // Half a step in, so the first one isn't the black opening picture.
            val times = LongArray(n) { ((it + 0.5) * length / n * 1e6).toLong() }
            VideoFrames(context, clip.uri, clip.probe, w, h).use { f ->
                f.read(times, job) { i, px ->
                    one.copyPixelsFromBuffer(px)
                    c.drawBitmap(one, (4 + i % side * (w + 4)).toFloat(), (4 + i / side * (h + 4)).toFloat(), null)
                }
            }
            save(sheet, format, out)
        } else {
            val at = (o.number("time").coerceIn(0.0, max(0.0, length - 0.1)) * 1e6).toLong()
            val picture = Bitmap.createBitmap(clip.probe.width, clip.probe.height, Bitmap.Config.ARGB_8888)
            VideoFrames(context, clip.uri, clip.probe, picture.width, picture.height).use { f -> f.read(longArrayOf(at), job) { _, px -> picture.copyPixelsFromBuffer(px) } }
            save(picture, format, out)
        }
        return format
    }

    // ── GIF ─────────────────────────────────────────────────────────────

    fun gif(context: Context, clip: Clip, start: Double, seconds: Double, fps: Double, width: Int, loop: Boolean, out: File, job: Job) {
        val total = clip.probe.duration ?: throw Fail("CORRUPT_FILE", "unknown duration")
        if (start >= total) throw Fail("INVALID_OPTIONS", "start beyond media")
        val length = min(seconds, total - start)
        val w = min(width, max(2, clip.probe.width / 2 * 2))
        val h = max(1, (w.toFloat() * clip.probe.height / clip.probe.width).roundToInt())
        val times = LongArray(max(1, (length * fps).toInt())) { ((start + it / fps) * 1e6).toLong() }
        ParcelFileDescriptor.open(out, ParcelFileDescriptor.MODE_READ_WRITE or ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE).use { fd ->
            val gif = Native.gifOpen(fd.fd, w, h, loop)
            if (gif == 0L) throw Fail("PROCESSING_FAILED", "can't write the GIF")
            var ok = false
            try {
                VideoFrames(context, clip.uri, clip.probe, w, h).use { f ->
                    f.read(times, job) { i, px ->
                        // GIF counts in hundredths of a second: spread the rounding so the total stays right.
                        val delay = ((i + 1) * 100 / fps).roundToLong() - (i * 100 / fps).roundToLong()
                        if (!Native.gifAdd(gif, px, delay.toInt())) throw Fail("STORAGE_FULL", "GIF not written")
                    }
                }
            } finally {
                ok = Native.gifClose(gif)
            }
            if (!ok) throw Fail("STORAGE_FULL", "GIF not finished")
        }
    }

    // ── Stickers ────────────────────────────────────────────────────────

    /**
     * WhatsApp's rules: 512×512 WebP, stills up to 100 KB, moving ones up to
     * 500 KB and 10 seconds, sound up to 256 KB. It doesn't say which "KB", so
     * the smaller one is used. https://github.com/WhatsApp/stickers
     */
    const val STICKER = 512
    private const val STILL_BYTES = 100_000
    private const val MOVING_BYTES = 500_000
    private const val SOUND_BYTES = 256_000

    private class Try(val quality: Int, val fps: Int, val detail: Int = STICKER)

    private val MOVING = listOf(Try(75, 15), Try(55, 15), Try(40, 15), Try(30, 12), Try(18, 10), Try(8, 8), Try(0, 8, 256), Try(0, 8, 128), Try(0, 5, 64))

    class Sticker(val picture: File, val sound: File?, val moving: Boolean)

    fun sticker(context: Context, clip: Clip, o: Options, dir: File, job: Job): Sticker {
        val look = Look(o.text("framing") == "fill", o.text("shape"))
        val out = File(dir, "sticker.webp")
        if (clip.probe.still) {
            val picture = load(context, clip.uri, STICKER * if (look.fill) 1 else 2)
            val framed = frame(picture, STICKER, look)
            picture.recycle()
            for (q in listOf(92, 80, 65, 45, 25, 5, 0)) {
                job.check()
                val bytes = Webp.compress(framed, q)
                if (bytes.size > STILL_BYTES) continue
                out.writeBytes(bytes)
                job.progress(1f)
                return Sticker(out, null, false)
            }
            throw Fail("PROCESSING_FAILED", "sticker stayed over the size limit")
        }

        val total = clip.probe.duration ?: throw Fail("CORRUPT_FILE", "unknown duration")
        val start = o.number("start")
        if (start >= total) throw Fail("INVALID_OPTIONS", "start beyond media")
        val length = min(min(o.number("duration"), 10.0), total - start)

        fun open(size: Int): Frames = if (clip.probe.format == "gif") GifFrames(GifFrames.open(context, clip.uri), size, look) else VideoFrames(context, clip.uri, clip.probe, size, size, look)

        // Weigh a few pictures first, to begin at a quality that has a chance.
        val step = job.part(0f, 0.15f)
        val samples = mutableListOf<Bitmap>()
        open(STICKER).use { f -> f.read(LongArray(6) { ((start + length * (it + 0.5) / 6) * 1e6).toLong() }, step) { _, px -> samples += bitmap(px, STICKER) } }
        var at = MOVING.indexOfFirst { t -> t.detail < STICKER || samples.map { Webp.compress(it, t.quality).size }.average() * t.fps * length * 0.75 < MOVING_BYTES }.coerceAtLeast(0)
        samples.forEach { it.recycle() }

        val most = MOVING.size
        val first = at
        while (at < most) {
            val from = 0.15f + 0.7f * (1 - 1f / (1 shl (at - first)))
            val to = 0.15f + 0.7f * (1 - 1f / (1 shl (at - first + 1)))
            val bytes = open(MOVING[at].detail).use { moving(it, start, length, MOVING[at], job.part(from, to)) }
            if (bytes.size <= MOVING_BYTES) {
                out.writeBytes(bytes)
                break
            }
            at += if (bytes.size > MOVING_BYTES * 2.5 && at + 2 < most) 2 else 1
        }
        if (at >= most) throw Fail("PROCESSING_FAILED", "sticker stayed over the size limit")

        var sound: File? = null
        if (o.on("sound") && clip.probe.audio != null) {
            val file = File(dir, "sticker.opus")
            val us = (start * 1e6).toLong()
            // A hair under the limit: the last sound packet is always filled up.
            Audio.run(context, clip.uri, AudioSpec("opus", kbps = 48, channels = 1, loudness = -16.0, fromUs = us, toUs = us + (min(length, 9.9) * 1e6).toLong()), file, job.part(0.85f, 1f))
            if (file.length() > SOUND_BYTES) throw Fail("PROCESSING_FAILED", "sticker sound too large")
            sound = file
        }
        job.progress(1f)
        return Sticker(out, sound, true)
    }

    private fun bitmap(px: java.nio.ByteBuffer, size: Int): Bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).also {
        px.clear()
        it.copyPixelsFromBuffer(px)
    }

    private fun moving(frames: Frames, start: Double, length: Double, t: Try, job: Job): ByteArray {
        val n = max(2, (length * t.fps).toInt())
        val times = LongArray(n) { ((start + it.toDouble() / t.fps) * 1e6).toLong() }
        val webp = Webp(STICKER, STICKER)
        val shown = Native.buffer(t.detail * t.detail * 4)
        val pool = Executors.newFixedThreadPool((Runtime.getRuntime().availableProcessors() - 1).coerceIn(1, 4))
        // Pictures are compressed side by side but have to be put together in order.
        class Waiting(val data: Future<ByteArray>, val blend: Boolean, val ms: Int)
        val line = ArrayDeque<Any>()
        fun settle(keep: Int) {
            while (line.size > keep) when (val x = line.removeFirst()) {
                is Waiting -> webp.add(x.data.get(), x.blend, x.ms)
                is Int -> webp.hold(x)
            }
        }
        try {
            frames.read(times, job) { i, px ->
                val ms = ((i + 1) * 1000L / t.fps - i * 1000L / t.fps).toInt()
                val kept = if (i == 0) -1f else Native.keepChanges(px, shown, t.detail, t.detail, 6)
                if (kept == 0f && i < n - 1) {
                    line += ms
                    return@read
                }
                if (kept < 0) {
                    px.clear()
                    shown.clear()
                    shown.put(px)
                    px.clear()
                }
                val picture = bitmap(px, t.detail)
                line += Waiting(pool.submit(Callable {
                    val full = if (t.detail == STICKER) picture else Bitmap.createScaledBitmap(picture, STICKER, STICKER, true)
                    Webp.compress(full, t.quality).also { full.recycle(); picture.recycle() }
                }), kept >= 0, ms)
                settle(8)
            }
            settle(0)
        } finally {
            pool.shutdownNow()
        }
        return webp.build()
    }

    /** A small still of a sticker, for WhatsApp's row of packs. */
    fun tray(sticker: File, out: File) {
        val picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(sticker)) { d, _, _ -> d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE }
        val small = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
        Canvas(small).drawBitmap(picture, null, Rect(0, 0, 96, 96), Paint(Paint.FILTER_BITMAP_FLAG))
        picture.recycle()
        out.outputStream().use { small.compress(Bitmap.CompressFormat.PNG, 100, it) }
        if (out.length() > 50_000) out.writeBytes(Webp.compress(small, 80))
    }
}
