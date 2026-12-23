package app.mediatools.mobile

import android.content.Context
import android.net.Uri
import android.os.StatFs
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URL
import java.security.SecureRandom

/** Large transfers, straight between the network and storage, without passing through the app's screen thread. */
object Net {
    /** Plain HTTP only to a computer on the same network; everything else has to be HTTPS. */
    fun check(address: String): URL {
        val url = URL(address)
        if (url.protocol == "https") return url
        val host = url.host
        val literal = Regex("^[0-9.]+$").matches(host) || host.startsWith("[")
        val near = host == "localhost" || literal && InetAddress.getByName(host).let { it.isSiteLocalAddress || it.isLoopbackAddress || it.isLinkLocalAddress }
        if (url.protocol != "http" || !near) throw Fail("INVALID_URL", "insecure address")
        return url
    }

    private fun open(address: String) = (check(address).openConnection() as HttpURLConnection).apply {
        connectTimeout = 15_000
        readTimeout = 120_000
        setRequestProperty("User-Agent", "MediaTools-Android")
    }

    fun upload(context: Context, address: String, uri: Uri, name: String, job: Job): String {
        val (_, size) = Probe.nameAndSize(context, uri)
        val edge = "mt" + ByteArray(12).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
        val safe = Gallery.clean(name).replace("\"", "")
        val head = "--$edge\r\nContent-Disposition: form-data; name=\"file\"; filename=\"$safe\"\r\nContent-Type: application/octet-stream\r\n\r\n".toByteArray()
        val tail = "\r\n--$edge--\r\n".toByteArray()
        val c = open(address)
        return guard(job) {
            c.requestMethod = "POST"
            c.doOutput = true
            c.setRequestProperty("Content-Type", "multipart/form-data; boundary=$edge")
            if (size > 0) c.setFixedLengthStreamingMode(size + head.size + tail.size) else c.setChunkedStreamingMode(1 shl 16)
            context.contentResolver.openInputStream(uri)!!.use { from ->
                c.outputStream.use { to ->
                    to.write(head)
                    pump(from, to, size, job)
                    to.write(tail)
                }
            }
            answer(c)
        }
    }

    fun download(context: Context, address: String, stem: String, extension: String, job: Job): Map<String, Any?> {
        val c = open(address)
        return guard(job) {
            if (c.responseCode !in 200..299) throw refused(c)
            Gallery.create(context, stem, extension) { to -> c.inputStream.use { pump(it, to, c.contentLengthLong, job) } }
        }
    }

    /** One file on YouTube's side. */
    class Piece(val url: String, val size: Long)

    /**
     * A video from YouTube, whose picture and sound come as two files, put together
     * here as they are. Without a picture, the sound alone in the [format] asked for.
     */
    fun grab(context: Context, video: Piece?, audio: Piece?, name: String, format: String, agent: String, dir: File, job: Job): Map<String, Any?> {
        val pieces = listOfNotNull(video, audio)
        val total = pieces.sumOf { it.size }
        // The pieces and the finished file are there at the same time for a moment.
        if (StatFs(context.cacheDir.path).availableBytes < total * 2 + 50_000_000) throw Fail("STORAGE_FULL")
        dir.mkdirs()
        var before = 0L
        val share = if (video != null || format == "m4a") 0.95f else 0.7f
        fun bring(p: Piece, file: String): Uri = File(dir, file).also {
            fetch(p, agent, it, job.part(share * before / total, share * (before + p.size) / total))
            before += p.size
        }.let(Uri::fromFile)

        val picture = video?.let { bring(it, "picture") }
        val sound = audio?.let { bring(it, "sound") }
        val out = File(dir, "out")
        val rest = job.part(share, 1f)
        val asIs = picture != null || format == "m4a" && Source(context, sound!!).use { it.tracks[0].mime == "audio/mp4a-latm" }
        if (asIs) Copy.run(context, listOfNotNull(picture?.let { Copy.Part(it, "video/") }, sound?.let { Copy.Part(it, "audio/") }), out, "mp4", job = rest)
        else Audio.run(context, sound!!, AudioSpec(format), out, rest)
        job.check()
        return Gallery.save(context, out, name, format)
    }

    /** In parts, the way YouTube's own player asks. A dropped connection goes on from where it was. */
    private fun fetch(piece: Piece, agent: String, to: File, job: Job) = FileOutputStream(to).use { file ->
        val b = ByteArray(1 shl 17)
        var done = 0L
        var misses = 0
        while (done < piece.size) {
            job.check()
            val before = done
            try {
                val c = URL(piece.url).also(::isYouTube).openConnection() as HttpURLConnection
                c.connectTimeout = 15_000
                c.readTimeout = 30_000
                c.setRequestProperty("User-Agent", agent)
                c.setRequestProperty("Range", "bytes=$done-${minOf(done + PART, piece.size) - 1}")
                when (c.responseCode) {
                    206 -> isYouTube(c.url)
                    403, 410 -> throw Fail("DOWNLOAD_EXPIRED", "HTTP ${c.responseCode}")
                    429 -> throw Fail("PLATFORM_RATE_LIMITED")
                    else -> throw IOException("HTTP ${c.responseCode}")
                }
                c.inputStream.use { from ->
                    while (true) {
                        job.check()
                        val n = from.read(b)
                        if (n < 0) break
                        file.write(b, 0, n)
                        done += n
                        job.progress(done.toFloat() / piece.size)
                    }
                }
                if (done == before) throw IOException("empty answer")
            } catch (e: IOException) {
                if (Engine.isFull(e)) throw Fail("STORAGE_FULL", null, e)
                misses = if (done > before) 1 else misses + 1
                if (misses > 5) throw Fail("PLATFORM_UNREACHABLE", e.message, e)
                repeat(misses * 10) {
                    job.check()
                    Thread.sleep(100)
                }
            }
        }
    }

    /** The addresses come from an answer over the network, so they are not taken at their word. */
    private fun isYouTube(url: URL) {
        if (url.protocol != "https" || !url.host.endsWith(".googlevideo.com")) throw Fail("INVALID_URL", "not YouTube's")
    }

    private const val PART = 10L shl 20

    private fun pump(from: InputStream, to: OutputStream, size: Long, job: Job) {
        val b = ByteArray(1 shl 17)
        var done = 0L
        while (true) {
            job.check()
            val n = from.read(b)
            if (n < 0) break
            to.write(b, 0, n)
            done += n
            if (size > 0) job.progress(done.toFloat() / size)
        }
        if (size > 0 && done < size) throw Fail("NETWORK_ERROR", "ended early")
    }

    private fun answer(c: HttpURLConnection): String {
        if (c.responseCode !in 200..299) throw refused(c)
        return c.inputStream.use { it.readBytes().decodeToString() }
    }

    private fun refused(c: HttpURLConnection): Fail {
        val body = runCatching { c.errorStream?.use { it.readBytes().decodeToString() } }.getOrNull().orEmpty()
        return Fail(Regex("\"code\"\\s*:\\s*\"([A-Z_]+)\"").find(body)?.groupValues?.get(1) ?: "SERVICE_UNAVAILABLE", "HTTP ${c.responseCode}")
    }

    private fun <T> guard(job: Job, work: () -> T): T = try {
        work()
    } catch (e: IOException) {
        if (job.cancelled) throw Cancelled()
        throw if (Engine.isFull(e)) Fail("STORAGE_FULL", null, e) else Fail("NETWORK_ERROR", e.message, e)
    }
}
