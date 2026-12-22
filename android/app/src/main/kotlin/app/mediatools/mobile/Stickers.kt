package app.mediatools.mobile

import android.app.Activity
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException

/**
 * The user's sticker packs, kept in the app's private folder.
 *
 * WhatsApp wants 3 to 30 stickers in a pack, all still or all moving. Until a
 * pack has three, its own stickers are repeated to fill it.
 */
class StickerStore(private val context: Context) {
    class Item(val file: String, val sound: String?, val emoji: String)
    class Pack(val id: String, var name: String, val moving: Boolean, var version: Int, val items: MutableList<Item>)

    private val root = File(context.filesDir, "stickers").apply { mkdirs() }
    private val index = AtomicFile(File(root, "index.json"))
    val drafts = File(context.cacheDir, "stickers").apply { mkdirs() }

    fun folder(pack: String) = File(root, pack)

    fun packs(): MutableList<Pack> = synchronized(LOCK) {
        val text = runCatching { index.readFully().decodeToString() }.getOrNull() ?: return mutableListOf()
        val list = JSONArray(text)
        (0 until list.length()).mapTo(mutableListOf()) { i ->
            val p = list.getJSONObject(i)
            val items = p.getJSONArray("items")
            Pack(
                p.getString("id"), p.getString("name"), p.getBoolean("moving"), p.getInt("version"),
                (0 until items.length()).mapTo(mutableListOf()) { j ->
                    items.getJSONObject(j).let { Item(it.getString("file"), it.optString("sound").ifEmpty { null }, it.getString("emoji")) }
                },
            )
        }
    }

    private fun save(packs: List<Pack>) {
        val list = JSONArray()
        for (p in packs) {
            val items = JSONArray()
            for (s in p.items) items.put(JSONObject().put("file", s.file).put("sound", s.sound ?: "").put("emoji", s.emoji))
            list.put(JSONObject().put("id", p.id).put("name", p.name).put("moving", p.moving).put("version", p.version).put("items", items))
        }
        val out = index.startWrite()
        try {
            out.write(list.toString().toByteArray())
            index.finishWrite(out)
        } catch (e: Exception) {
            index.failWrite(out)
            throw e
        }
        context.contentResolver.notifyChange(StickerProvider.root(context), null)
    }

    /** Move a finished sticker into a pack, or into a new one when [packId] is null. */
    fun add(packId: String?, name: String, picture: String, sound: String?, moving: Boolean, emoji: String): Pack = synchronized(LOCK) {
        val from = draft(picture)
        val packs = packs()
        val pack = if (packId == null) Pack("p" + System.currentTimeMillis().toString(36), name.take(100), moving, 0, mutableListOf()).also { packs.add(0, it) }
        else packs.first { it.id == packId }
        if (pack.moving != moving) throw Fail("STICKER_KIND")
        if (pack.items.size >= MOST) throw Fail("STICKER_PACK_FULL")
        val dir = folder(pack.id).apply { mkdirs() }
        val stem = "s" + System.currentTimeMillis().toString(36)
        from.copyTo(File(dir, "$stem.webp"))
        if (sound != null) draft(sound).copyTo(File(dir, "$stem.opus"))
        if (pack.items.isEmpty()) Pictures.tray(File(dir, "$stem.webp"), File(dir, TRAY))
        pack.items += Item("$stem.webp", sound?.let { "$stem.opus" }, emoji)
        pack.version++
        save(packs)
        pack
    }

    /** Only files this app just made may be added. */
    private fun draft(path: String): File = File(path).canonicalFile.also {
        if (it.parentFile?.parentFile != drafts.canonicalFile || !it.isFile) throw Fail("JOB_NOT_FOUND")
    }

    fun rename(id: String, name: String) = change(id) { it.name = name.take(100) }

    /** Take a sticker out; a pack left with none goes with it. */
    fun remove(id: String, file: String) = synchronized(LOCK) {
        if (packs().any { p -> p.id == id && p.items.all { it.file == file } }) return delete(id)
        change(id) { p ->
            val item = p.items.firstOrNull { it.file == file } ?: return@change
            p.items -= item
            val dir = folder(id)
            File(dir, item.file).delete()
            item.sound?.let { File(dir, it).delete() }
            Pictures.tray(File(dir, p.items[0].file), File(dir, TRAY))
        }
    }

    fun delete(id: String) = synchronized(LOCK) {
        val packs = packs()
        if (packs.removeAll { it.id == id }) {
            save(packs)
            folder(id).deleteRecursively()
        }
    }

    private fun change(id: String, how: (Pack) -> Unit) = synchronized(LOCK) {
        val packs = packs()
        val pack = packs.firstOrNull { it.id == id } ?: throw Fail("JOB_NOT_FOUND")
        how(pack)
        pack.version++
        save(packs)
    }

    fun toMaps(): List<Map<String, Any?>> = packs().map { p ->
        mapOf(
            "id" to p.id, "name" to p.name, "moving" to p.moving, "added" to added(p.id),
            "items" to p.items.map { mapOf("file" to it.file, "path" to File(folder(p.id), it.file).path, "sound" to it.sound?.let { s -> File(folder(p.id), s).path }, "emoji" to it.emoji) },
        )
    }

    /** Is the pack in WhatsApp? Null when WhatsApp isn't installed or doesn't say. */
    private fun added(id: String): Boolean? {
        val answers = WHATSAPP.filter { installed(it) }.map { app ->
            runCatching {
                val uri = Uri.Builder().scheme("content").authority("$app.provider.sticker_whitelist_check").appendPath("is_whitelisted")
                    .appendQueryParameter("authority", StickerProvider.authority(context)).appendQueryParameter("identifier", id).build()
                context.contentResolver.query(uri, null, null, null, null)?.use { it.moveToFirst() && it.getInt(it.getColumnIndexOrThrow("result")) == 1 }
            }.getOrNull()
        }
        return if (answers.all { it == null }) null else answers.any { it == true }
    }

    private fun installed(app: String) = runCatching { context.packageManager.getApplicationInfo(app, 0).enabled }.getOrDefault(false)

    /** Ask WhatsApp to add the pack; it shows its own question to the user. */
    fun send(activity: Activity, id: String, request: Int) {
        val pack = packs().firstOrNull { it.id == id && it.items.isNotEmpty() } ?: throw Fail("JOB_NOT_FOUND")
        val apps = WHATSAPP.filter { installed(it) }
        if (apps.isEmpty()) throw Fail("WHATSAPP_MISSING")
        val intent = Intent("com.whatsapp.intent.action.ENABLE_STICKER_PACK")
            .putExtra("sticker_pack_id", pack.id)
            .putExtra("sticker_pack_authority", StickerProvider.authority(context))
            .putExtra("sticker_pack_name", pack.name)
        if (apps.size == 1) intent.setPackage(apps[0])
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(if (apps.size == 1) intent else Intent.createChooser(intent, null), request)
        } catch (e: android.content.ActivityNotFoundException) {
            throw Fail("WHATSAPP_OLD", null, e)
        }
    }

    companion object {
        const val MOST = 30
        const val LEAST = 3
        const val TRAY = "tray.png"
        private val WHATSAPP = listOf("com.whatsapp", "com.whatsapp.w4b")
        private val LOCK = Any()
    }
}

/**
 * How WhatsApp reads the packs. Paths and column names are WhatsApp's:
 * https://github.com/WhatsApp/stickers/tree/main/Android
 * Only WhatsApp can reach this (see readPermission in the manifest).
 */
class StickerProvider : ContentProvider() {
    private val store by lazy { StickerStore(context!!) }

    override fun onCreate() = true

    /** File names as WhatsApp sees them. "r1~name" is a repeat of "name". */
    private fun listed(p: StickerStore.Pack): List<Pair<String, StickerStore.Item>> {
        val out = p.items.map { "" to it }.toMutableList()
        var turn = 1
        while (out.isNotEmpty() && out.size < StickerStore.LEAST) for (s in p.items) if (out.size < StickerStore.LEAST) out += "r${turn++}~" to s
        return out
    }

    override fun query(uri: Uri, projection: Array<String>?, selection: String?, args: Array<String>?, sort: String?): Cursor {
        val path = uri.pathSegments
        val cursor = when {
            path.firstOrNull() == "metadata" && path.size <= 2 -> MatrixCursor(PACK_COLUMNS).apply {
                for (p in store.packs()) if (p.items.isNotEmpty() && (path.size == 1 || path[1] == p.id))
                    addRow(arrayOf<Any?>(p.id, p.name, "MediaTools", StickerStore.TRAY, "", "", "", "", "", "", p.version.toString(), 0, if (p.moving) 1 else 0))
            }
            path.firstOrNull() == "stickers" && path.size == 2 -> MatrixCursor(STICKER_COLUMNS).apply {
                store.packs().firstOrNull { it.id == path[1] }?.let { p ->
                    for ((mark, s) in listed(p)) addRow(arrayOf<Any?>(mark + s.file, s.emoji, "", s.sound?.let { mark + it }))
                }
            }
            else -> throw IllegalArgumentException("Unknown URI: $uri")
        }
        cursor.setNotificationUri(context!!.contentResolver, uri)
        return cursor
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val path = uri.pathSegments
        // Matched against the pack's own list, so no other file can be asked for.
        val pack = if (mode == "r" && path.size == 3 && path[0] == "stickers_asset") store.packs().firstOrNull { it.id == path[1] } else null
        val name = path.lastOrNull().orEmpty().substringAfter('~')
        if (pack == null || name != StickerStore.TRAY && pack.items.none { it.file == name || it.sound == name }) throw FileNotFoundException("No such sticker: $uri")
        return ParcelFileDescriptor.open(File(store.folder(pack.id), name), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun openAssetFile(uri: Uri, mode: String): AssetFileDescriptor = openFile(uri, mode).let { AssetFileDescriptor(it, 0, it.statSize) }

    override fun getType(uri: Uri): String = when (uri.pathSegments.firstOrNull()) {
        "metadata" -> "vnd.android.cursor.${if (uri.pathSegments.size == 1) "dir" else "item"}/vnd.${uri.authority}.metadata"
        "stickers" -> "vnd.android.cursor.dir/vnd.${uri.authority}.stickers"
        "stickers_asset" -> uri.lastPathSegment.orEmpty().let { if (it.endsWith(".opus")) "audio/ogg" else if (it == StickerStore.TRAY) "image/png" else "image/webp" }
        else -> throw IllegalArgumentException("Unknown URI: $uri")
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, args: Array<String>?): Int = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?): Int = throw UnsupportedOperationException()

    companion object {
        fun authority(context: Context) = "${context.packageName}.stickers"
        fun root(context: Context): Uri = Uri.parse("content://${authority(context)}/metadata")

        private val PACK_COLUMNS = arrayOf(
            "sticker_pack_identifier", "sticker_pack_name", "sticker_pack_publisher", "sticker_pack_icon", "android_play_store_link", "ios_app_download_link",
            "sticker_pack_publisher_email", "sticker_pack_publisher_website", "sticker_pack_privacy_policy_website", "sticker_pack_license_agreement_website",
            "image_data_version", "whatsapp_will_not_cache_stickers", "animated_sticker_pack",
        )
        private val STICKER_COLUMNS = arrayOf("sticker_file_name", "sticker_emoji", "sticker_accessibility_text", "sticker_sound_file_name")
    }
}
