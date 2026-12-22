package app.mediatools.mobile

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.OutputStream

/** Finished files live in the phone's own folders, so the gallery and other apps see them at once. No permission needed. */
object Gallery {
    private val MIME = mapOf(
        "mp4" to "video/mp4", "mov" to "video/quicktime", "webm" to "video/webm", "mkv" to "video/x-matroska", "avi" to "video/x-msvideo",
        "mp3" to "audio/mpeg", "wav" to "audio/x-wav", "m4a" to "audio/mp4", "aac" to "audio/aac", "flac" to "audio/flac", "ogg" to "audio/ogg", "opus" to "audio/ogg",
        "jpg" to "image/jpeg", "png" to "image/png", "webp" to "image/webp", "gif" to "image/gif",
        "srt" to "application/x-subrip", "vtt" to "text/vtt", "txt" to "text/plain", "zip" to "application/zip",
    )

    fun mimeOf(extension: String) = MIME[extension] ?: "application/octet-stream"

    fun kindOf(mime: String) = when (mime.substringBefore('/')) {
        "video" -> "video"
        "audio" -> "audio"
        "image" -> "image"
        else -> "text"
    }

    private fun place(kind: String): Pair<Uri, String> = when (kind) {
        "video" -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to Environment.DIRECTORY_MOVIES
        "audio" -> MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to Environment.DIRECTORY_MUSIC
        "image" -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to Environment.DIRECTORY_PICTURES
        else -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to Environment.DIRECTORY_DOWNLOADS
    }

    /** Characters no file name may hold, on this phone or a computer it is copied to. */
    fun clean(name: String): String = name.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), " ").replace(Regex("\\s+"), " ").trim(' ', '.').take(120).ifEmpty { "MediaTools" }

    /** Create a file and fill it; it appears to other apps only once it is complete. */
    fun create(context: Context, stem: String, extension: String, fill: (OutputStream) -> Unit): Map<String, Any?> {
        val mime = mimeOf(extension)
        val kind = kindOf(mime)
        val (collection, folder) = place(kind)
        val resolver = context.contentResolver
        val row = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "${clean(stem)}.$extension")
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "$folder/MediaTools")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, row) ?: throw Fail("STORAGE_FULL", "no gallery entry")
        try {
            resolver.openFileDescriptor(uri, "w")!!.use { fd -> FileOutputStream(fd.fileDescriptor).use(fill) }
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        } catch (e: Throwable) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
        val (name, size) = Probe.nameAndSize(context, uri)
        return mapOf("uri" to uri.toString(), "name" to name, "size" to size, "mime" to mime, "kind" to kind)
    }

    fun save(context: Context, file: File, stem: String, extension: String): Map<String, Any?> = create(context, stem, extension) { out ->
        FileInputStream(file).channel.use { from ->
            val to = (out as FileOutputStream).channel
            var at = 0L
            while (at < from.size()) {
                val n = from.transferTo(at, from.size() - at, to)
                if (n <= 0) throw Fail("STORAGE_FULL")
                at += n
            }
        }
    }

    /** Everything this app has made, newest first. */
    fun list(context: Context): List<Map<String, Any?>> {
        val files = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val columns = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.MIME_TYPE, MediaStore.MediaColumns.DATE_ADDED, MediaStore.MediaColumns.DURATION)
        val out = mutableListOf<Map<String, Any?>>()
        context.contentResolver.query(
            files, columns, "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 0",
            arrayOf(context.packageName), "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC",
        )?.use {
            while (it.moveToNext()) {
                val mime = it.getString(3) ?: continue
                val kind = kindOf(mime)
                out += mapOf(
                    "uri" to ContentUris.withAppendedId(place(kind).first, it.getLong(0)).toString(), "name" to it.getString(1), "size" to it.getLong(2),
                    "mime" to mime, "kind" to kind, "added" to it.getLong(4) * 1000, "duration" to if (it.isNull(5)) null else it.getLong(5) / 1000.0,
                )
            }
        }
        return out
    }

    fun delete(context: Context, uri: Uri): Boolean = context.contentResolver.delete(uri, null, null) > 0

    fun view(context: Context, uri: Uri, mime: String) {
        context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    fun share(context: Context, uris: List<Uri>, mime: String) {
        val intent = if (uris.size == 1) Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
        else Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
        intent.setType(mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // The read permission travels with the clip data.
        intent.clipData = android.content.ClipData.newUri(context.contentResolver, "", uris[0]).apply { uris.drop(1).forEach { addItem(android.content.ClipData.Item(it)) } }
        context.startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
