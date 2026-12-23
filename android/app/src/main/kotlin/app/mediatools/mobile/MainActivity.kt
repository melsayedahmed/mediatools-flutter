package app.mediatools.mobile

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Size
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** The Dart side's door to Android (lib/core/native.dart has the other half). */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newFixedThreadPool(3)
    private var events: EventChannel.EventSink? = null
    private var preview: Preview? = null
    private var waitingPick: MethodChannel.Result? = null
    private var waitingPack: MethodChannel.Result? = null
    private var shared: Map<String, Any?>? = null
    private lateinit var engine: Engine
    private val prefs by lazy { getSharedPreferences("app", Context.MODE_PRIVATE) }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null) shared = incoming(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        engine = Engine(applicationContext) { e -> main.post { events?.success(e) } }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "mt/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                events = sink
            }

            override fun onCancel(arguments: Any?) {
                events = null
            }
        })
        MethodChannel(messenger, "mt").setMethodCallHandler { call, result ->
            try {
                handle(flutterEngine, call, result)
            } catch (e: Fail) {
                result.error(e.code, e.message, null)
            } catch (e: Exception) {
                result.error("INTERNAL_ERROR", e.message, null)
            }
        }
    }

    /** Off the screen thread, with the answer brought back to it. */
    private fun later(result: MethodChannel.Result, work: () -> Any?) = io.execute {
        try {
            val value = work()
            // Dart has no word for Kotlin's "nothing", and sending it would end the app.
            main.post { result.success(value.takeIf { it != Unit }) }
        } catch (e: Throwable) {
            main.post { result.error((e as? Fail)?.code ?: if (e is SecurityException || e is java.io.FileNotFoundException) "CONTENT_UNAVAILABLE" else "INTERNAL_ERROR", e.message, null) }
        }
    }

    private fun handle(flutter: FlutterEngine, call: MethodCall, result: MethodChannel.Result) {
        fun text(key: String) = call.argument<String>(key)!!
        when (call.method) {
            "init" -> {
                result.success(mapOf("settings" to prefs.all, "shared" to shared, "version" to packageManager.getPackageInfo(packageName, 0).versionName, "android" to Build.VERSION.SDK_INT))
                shared = null
            }
            "set" -> {
                val value = call.argument<String>("value")
                prefs.edit().apply { if (value == null) remove(text("key")) else putString(text("key"), value) }.apply()
                // Tell Android too: it draws the screen before Flutter's first frame.
                if (text("key") == "theme" && Build.VERSION.SDK_INT >= 31) getSystemService(UiModeManager::class.java).setApplicationNightMode(
                    when (value) { "dark" -> UiModeManager.MODE_NIGHT_YES; "light" -> UiModeManager.MODE_NIGHT_NO; else -> UiModeManager.MODE_NIGHT_AUTO },
                )
                result.success(null)
            }

            "pick" -> pick(call.argument<List<String>>("kinds")!!, call.argument<Boolean>("many") == true, text("from"), result)
            "probe" -> later(result) { Probe.of(this, Uri.parse(text("uri"))).toMap() }
            "thumb" -> later(result) { thumb(Uri.parse(text("uri")), call.argument<Int>("width")!!) }
            "readText" -> later(result) { contentResolver.openInputStream(Uri.parse(text("uri")))!!.use { s -> s.readNBytes(2_000_000).decodeToString() } }

            "run" -> {
                askToNotify()
                engine.run(text("id"), text("tool"), call.argument<List<String>>("inputs")!!, call.argument<Map<String, Any?>>("options")!!, call.argument<String>("name"))
                result.success(null)
            }
            "upload" -> transfer(result) {
                val id = text("id")
                val url = text("url")
                val uri = Uri.parse(text("uri"))
                val name = text("name")
                io.execute { networkJob(id) { job -> mapOf("body" to Net.upload(applicationContext, url, uri, name, job)) } }
            }
            "download" -> transfer(result) {
                val id = text("id")
                val url = text("url")
                val name = text("name")
                io.execute {
                    networkJob(id) { job -> mapOf("files" to listOf(Net.download(applicationContext, url, name.substringBeforeLast('.'), name.substringAfterLast('.', "bin").lowercase(), job))) }
                }
            }
            "grab" -> transfer(result) {
                fun piece(key: String) = call.argument<Map<String, Any?>>(key)?.let { Net.Piece(it["url"] as String, (it["size"] as Number).toLong()) }
                val id = text("id")
                val (video, audio) = piece("video") to piece("audio")
                val name = text("name")
                val format = text("format")
                val agent = text("agent")
                io.execute {
                    val dir = java.io.File(cacheDir, "work/$id")
                    networkJob(id) { job ->
                        try {
                            mapOf("files" to listOf(Net.grab(applicationContext, video, audio, name, format, agent, dir, job)))
                        } finally {
                            dir.deleteRecursively()
                        }
                    }
                }
            }
            "cancel" -> {
                engine.cancel(text("id"))
                transfers[text("id")]?.cancelled = true
                result.success(null)
            }
            "work" -> {
                if (call.argument<Boolean>("on") == true) WorkService.begin(this, text("title"), text("channel"), call.argument<Boolean>("network") == true)
                else WorkService.finish(this, call.argument<String>("message"))
                result.success(null)
            }
            "workProgress" -> {
                WorkService.progress(this, call.argument<Int>("percent")!!)
                result.success(null)
            }

            "files" -> later(result) { Gallery.list(this) }
            "deleteFile" -> later(result) { Gallery.delete(this, Uri.parse(text("uri"))) }
            "view" -> {
                Gallery.view(this, Uri.parse(text("uri")), text("mime"))
                result.success(null)
            }
            "share" -> {
                Gallery.share(this, call.argument<List<String>>("uris")!!.map(Uri::parse), text("mime"))
                result.success(null)
            }
            "open" -> {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(text("url"))))
                result.success(null)
            }

            "packs" -> later(result) { engine.stickers.toMaps() }
            "packAdd" -> later(result) {
                engine.stickers.add(call.argument("pack"), text("name"), text("sticker"), call.argument("sound"), call.argument<Boolean>("moving")!!, text("emoji")).id
            }
            "packRename" -> later(result) { engine.stickers.rename(text("pack"), text("name")) }
            "packRemove" -> later(result) { engine.stickers.remove(text("pack"), text("file")) }
            "packDelete" -> later(result) { engine.stickers.delete(text("pack")) }
            "packSend" -> {
                engine.stickers.send(this, text("pack"), REQUEST_PACK)
                waitingPack?.success("cancelled")
                waitingPack = result
            }
            "stickerSave" -> later(result) { Gallery.save(this, java.io.File(text("path")), text("name"), "webp") }

            "playerOpen" -> {
                preview?.close()
                val p = Preview(this, flutter.renderer) { e -> events?.success(e) }
                preview = p
                p.open(uriOf(text("uri")), call.argument<Boolean>("play") == true)
                result.success(p.id)
            }
            "playerPlay" -> {
                preview?.takeIf { it.id == call.argument<Number>("id")!!.toLong() }?.play(call.argument<Boolean>("on")!!)
                result.success(null)
            }
            "playerSeek" -> {
                preview?.takeIf { it.id == call.argument<Number>("id")!!.toLong() }?.seek(call.argument<Double>("to")!!)
                result.success(null)
            }
            "playerClose" -> {
                if (preview?.id == call.argument<Number>("id")!!.toLong()) {
                    preview?.close()
                    preview = null
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun uriOf(text: String): Uri = if (text.startsWith("/")) Uri.fromFile(java.io.File(text)) else Uri.parse(text)

    // ── Transfers ───────────────────────────────────────────────────────

    private val transfers = java.util.concurrent.ConcurrentHashMap<String, Job>()

    private fun transfer(result: MethodChannel.Result, start: () -> Unit) {
        askToNotify()
        start()
        result.success(null)
    }

    private fun networkJob(id: String, work: (Job) -> Map<String, Any?>) {
        val job = Job(id) { p -> main.post { events?.success(mapOf("type" to "job", "id" to id, "progress" to p.toDouble())) } }
        transfers[id] = job
        val end = try {
            work(job)
        } catch (e: Cancelled) {
            mapOf("cancelled" to true)
        } catch (e: Throwable) {
            android.util.Log.w("MediaTools", "transfer failed", e)
            mapOf("error" to ((e as? Fail)?.code ?: "NETWORK_ERROR"))
        }
        transfers.remove(id)
        main.post { events?.success(mapOf("type" to "job", "id" to id) + end) }
    }

    // ── Choosing files ──────────────────────────────────────────────────

    private fun pick(kinds: List<String>, many: Boolean, from: String, result: MethodChannel.Result) {
        waitingPick?.success(emptyList<Any>())
        waitingPick = null
        val visual = kinds.all { it == "video" || it == "image" }
        val intent = if (from == "gallery" && visual && Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                if (kinds.size == 1) type = "${kinds[0]}/*"
                if (many) putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, 10)
            }
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).apply {
                type = if (kinds.size == 1 && kinds[0] != "text") "${kinds[0]}/*" else "*/*"
                // Subtitles come with all sorts of types, so they are recognised by what is inside.
                if (kinds.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, kinds.map { "$it/*" }.toTypedArray())
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, many)
            }
        }
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQUEST_PICK)
        waitingPick = result
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            REQUEST_PICK -> {
                val result = waitingPick ?: return
                waitingPick = null
                val clip = data?.clipData
                val uris = if (resultCode != Activity.RESULT_OK) emptyList() else if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOfNotNull(data?.data)
                later(result) { uris.map(::describe) }
            }
            REQUEST_PACK -> {
                val result = waitingPack ?: return
                waitingPack = null
                val problem = data?.getStringExtra("validation_error")
                if (problem != null) android.util.Log.w("MediaTools", "WhatsApp refused the pack: $problem")
                if (problem != null) result.error("WHATSAPP_REFUSED", problem, null) else result.success(if (resultCode == Activity.RESULT_OK) "added" else "cancelled")
            }
            else -> @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        }
    }

    private fun describe(uri: Uri): Map<String, Any?> = Probe.nameAndSize(this, uri).let { (name, size) -> mapOf("uri" to uri.toString(), "name" to name, "size" to size) }

    private fun thumb(uri: Uri, width: Int): ByteArray? {
        val picture: Bitmap? = runCatching { contentResolver.loadThumbnail(uri, Size(width, width), null) }.getOrNull() ?: runCatching {
            MediaMetadataRetriever().use { r ->
                r.setDataSource(this, uri)
                r.getScaledFrameAtTime(-1, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, width, width)
            }
        }.getOrNull()
        return picture?.let { p -> ByteArrayOutputStream().also { p.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray() }
    }

    // ── Shared from other apps ──────────────────────────────────────────

    private fun incoming(intent: Intent?): Map<String, Any?>? {
        if (intent?.action != Intent.ACTION_SEND && intent?.action != Intent.ACTION_SEND_MULTIPLE) return null
        @Suppress("DEPRECATION")
        val uris = if (intent.action == Intent.ACTION_SEND) listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)) else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        // Another app must not be able to point this one at its own private files.
        val safe = uris.filter { it.scheme == "content" && it.authority?.startsWith(packageName) != true }.take(10)
        if (safe.isNotEmpty()) return mapOf("files" to safe.map(::describe), "mime" to (intent.type ?: ""))
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.let { mapOf("text" to it.take(4000)) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        incoming(intent)?.let { events?.success(mapOf("type" to "shared") + it) }
    }

    private fun askToNotify() {
        if (Build.VERSION.SDK_INT < 33 || prefs.contains("askedNotify") || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == android.content.pm.PackageManager.PERMISSION_GRANTED) return
        prefs.edit().putString("askedNotify", "1").apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFY)
    }

    // ── Coming and going ────────────────────────────────────────────────

    override fun onPause() {
        // Still allowed to start the service here, just before the app leaves the screen.
        if (!isChangingConfigurations && !isFinishing) WorkService.left(this)
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        WorkService.returned(this)
    }

    override fun onStop() {
        preview?.play(false)
        super.onStop()
    }

    override fun onDestroy() {
        preview?.close()
        preview = null
        io.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val REQUEST_PICK = 11
        const val REQUEST_PACK = 12
        const val REQUEST_NOTIFY = 13
    }
}
