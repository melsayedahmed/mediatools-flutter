package app.mediatools.mobile

import android.net.Uri
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Test
import java.io.File

/**
 * Runs every case tool/device_check.py put in files/check/cases.json and leaves
 * the results there. The script then judges them on the computer with FFprobe,
 * so this app never marks its own work.
 */
class CasesTest {
    @Test
    fun run() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val home = File(context.filesDir, "check")
        val results = File(home, "out").apply { deleteRecursively(); mkdirs() }
        val engine = Engine(context) {}
        val report = JSONArray()
        val cases = JSONArray(File(home, "cases.json").readText())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val row = JSONObject().put("name", name)
            val dir = File(context.cacheDir, "check/$name").apply { deleteRecursively(); mkdirs() }
            val began = System.nanoTime()
            var top = 0f
            var steps = 0
            val job = Job(name) {
                top = it
                steps++
            }
            try {
                val inputs = c.getJSONArray("inputs")
                val clips = (0 until inputs.length()).map { Uri.fromFile(File(home, "in/" + inputs.getString(it))) }.map { Clip(it, Probe.of(context, it)) }
                row.put("probe", JSONObject(clips[0].probe.toMap()))
                val o = c.optJSONObject("options") ?: JSONObject()
                val options = Options(o.keys().asSequence().associateWith { o.get(it) })
                when (val tool = c.getString("tool")) {
                    "media-info" -> {}
                    "sticker-maker" -> {
                        val s = Pictures.sticker(context, clips[0], options, dir, job)
                        s.picture.copyTo(File(results, "$name.webp"))
                        s.sound?.copyTo(File(results, "$name.opus"))
                        Pictures.tray(s.picture, File(results, "$name.png"))
                        row.put("moving", s.moving).put("sound", s.sound != null).put("file", "$name.webp")
                    }
                    else -> {
                        val out = File(dir, "out")
                        val ext = engine.process(tool, clips, options, out, dir, job)
                        out.copyTo(File(results, "$name.$ext"))
                        row.put("file", "$name.$ext")
                    }
                }
            } catch (e: Fail) {
                row.put("error", e.code).put("detail", e.message)
            } catch (e: Throwable) {
                row.put("error", "CRASH").put("detail", e.stackTraceToString().take(1500))
            }
            row.put("ms", (System.nanoTime() - began) / 1_000_000).put("progress", top.toDouble()).put("steps", steps)
            report.put(row)
            dir.deleteRecursively()
            File(home, "report.json").writeText(report.toString())
        }
        File(home, "done").writeText("ok")
    }
}
