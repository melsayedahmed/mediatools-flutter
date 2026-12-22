package app.mediatools.mobile

import android.content.Context
import android.net.Uri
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
    } catch (e: java.io.IOException) {
        if (job.cancelled) throw Cancelled()
        throw if (Engine.isFull(e)) Fail("STORAGE_FULL", null, e) else Fail("NETWORK_ERROR", e.message, e)
    }
}
