package app.mediatools.mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Movie
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaFormat
import android.net.Uri
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/** How a picture sits in its frame. */
class Look(val fill: Boolean = false, val shape: String = "square")

/** Gives pictures of a video at chosen moments, as RGBA rows from the top, colours multiplied by transparency. */
interface Frames : AutoCloseable {
    fun read(times: LongArray, job: Job, each: (index: Int, pixels: ByteBuffer) -> Unit)
}

/**
 * Decodes with the phone's video chip and lets the graphics chip do the
 * scaling, cropping, rotating and rounding, so only small finished pictures
 * ever reach memory.
 */
class VideoFrames(private val context: Context, private val uri: Uri, private val probe: Probe, private val w: Int, private val h: Int, private val look: Look = Look()) : Frames {
    private val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    private val egl: android.opengl.EGLContext
    private val canvas: android.opengl.EGLSurface
    private val program: Int
    private val texture: SurfaceTexture
    private val surface: Surface
    private val waiter = HandlerThread("frames").apply { start() }
    private val arrived = Semaphore(0)
    private val pixels = Native.buffer(w * h * 4)
    private val matrix = FloatArray(16)

    init {
        val version = IntArray(2)
        EGL14.eglInitialize(display, version, 0, version, 1)
        val configs = arrayOfNulls<EGLConfig>(1)
        val wanted = intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE,
        )
        EGL14.eglChooseConfig(display, wanted, 0, configs, 0, 1, IntArray(1), 0)
        egl = EGL14.eglCreateContext(display, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
        canvas = EGL14.eglCreatePbufferSurface(display, configs[0], intArrayOf(EGL14.EGL_WIDTH, w, EGL14.EGL_HEIGHT, h, EGL14.EGL_NONE), 0)
        if (!EGL14.eglMakeCurrent(display, canvas, canvas, egl)) throw Fail("PROCESSING_FAILED", "no graphics context ${EGL14.eglGetError()}")

        program = GLES20.glCreateProgram()
        for ((type, code) in listOf(GLES20.GL_VERTEX_SHADER to VERTEX, GLES20.GL_FRAGMENT_SHADER to FRAGMENT)) {
            val s = GLES20.glCreateShader(type)
            GLES20.glShaderSource(s, code)
            GLES20.glCompileShader(s)
            GLES20.glAttachShader(program, s)
        }
        GLES20.glLinkProgram(program)
        val linked = IntArray(1)
        GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, linked, 0)
        if (linked[0] == 0) throw Fail("PROCESSING_FAILED", "shader: ${GLES20.glGetProgramInfoLog(program)}")

        val id = IntArray(1)
        GLES20.glGenTextures(1, id, 0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, id[0])
        for ((k, v) in listOf(GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR, GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR, GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE, GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE))
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, k, v)
        texture = SurfaceTexture(id[0])
        texture.setOnFrameAvailableListener({ arrived.release() }, Handler(waiter.looper))
        surface = Surface(texture)
        setUp()
    }

    private fun setUp() {
        GLES20.glUseProgram(program)
        GLES20.glViewport(0, 0, w, h)
        val quad = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder()).asFloatBuffer().put(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
        quad.position(0)
        val pos = GLES20.glGetAttribLocation(program, "aPos")
        GLES20.glEnableVertexAttribArray(pos)
        GLES20.glVertexAttribPointer(pos, 2, GLES20.GL_FLOAT, false, 0, quad)

        val picture = probe.width.toFloat() / probe.height
        val frame = w.toFloat() / h
        val wide = picture > frame
        val sx = if (wide == look.fill) picture / frame else 1f
        val sy = if (wide == look.fill) 1f else frame / picture
        uniform("uScale", sx, sy)
        val angle = Math.toRadians(probe.rotation.toDouble())
        uniform("uTurn", Math.cos(angle).toFloat(), Math.sin(angle).toFloat())
        // Average several points when shrinking a lot, or fine detail turns into flicker.
        val shrink = max(probe.width / (w * sx), probe.height / (h * sy))
        GLES20.glUniform1f(GLES20.glGetUniformLocation(program, "uTaps"), min(4f, max(1f, ceil(shrink))))
        uniform("uPixel", 2f / (w * sx), 2f / (h * sy))
        uniform("uSize", w.toFloat(), h.toFloat())
        // 0 for no cut-out; a circle is a square with corners as round as they get.
        val side = min(w, h).toFloat()
        val corner = if (!look.fill) 0f else when (look.shape) {
            "circle" -> side / 2
            "rounded" -> side * 72 / 512
            else -> 0f
        }
        GLES20.glUniform1f(GLES20.glGetUniformLocation(program, "uCorner"), corner)
    }

    private fun uniform(name: String, a: Float, b: Float) = GLES20.glUniform2f(GLES20.glGetUniformLocation(program, name), a, b)

    private fun paint() {
        if (!arrived.tryAcquire(4, TimeUnit.SECONDS)) throw Fail("PROCESSING_FAILED", "video frame didn't arrive")
        texture.updateTexImage()
        texture.getTransformMatrix(matrix)
        GLES20.glUniformMatrix4fv(GLES20.glGetUniformLocation(program, "uMatrix"), 1, false, matrix, 0)
        GLES20.glClearColor(0f, 0f, 0f, 0f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        pixels.clear()
        GLES20.glReadPixels(0, 0, w, h, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
        GLES20.glGetError().let { if (it != 0) throw Fail("PROCESSING_FAILED", "graphics error $it") }
        pixels.clear()
    }

    override fun read(times: LongArray, job: Job, each: (Int, ByteBuffer) -> Unit) {
        Source(context, uri).use { source ->
            val track = source.track("video/")
            if (track < 0) throw Fail("NO_VIDEO_TRACK")
            source.select(track)
            val format = source.tracks[track]
            // Rotation is done in the shader, the same way on every phone.
            format.setInteger(MediaFormat.KEY_ROTATION, 0)
            if (Build.VERSION.SDK_INT >= 31 && probe.hdr) format.setInteger(MediaFormat.KEY_COLOR_TRANSFER_REQUEST, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
            val codec = try {
                MediaCodec.createDecoderByType(format.mime).also { it.configure(format, surface, null, 0) }
            } catch (e: Exception) {
                throw Fail("UNSUPPORTED_FORMAT", "no decoder for ${format.mime}", e)
            }
            try {
                codec.start()
                source.seek(times[0])
                val info = MediaCodec.BufferInfo()
                var next = 0
                var held = -1
                var jumpedFor = 0
                var fed = false

                /** The held picture is on screen until [until]: hand it out for every moment before that. */
                fun show(until: Long) {
                    if (held < 0) return
                    val index = held
                    held = -1
                    if (times[next] >= until) {
                        codec.releaseOutputBuffer(index, false)
                        return
                    }
                    codec.releaseOutputBuffer(index, true)
                    paint()
                    while (next < times.size && times[next] < until) {
                        each(next, pixels)
                        pixels.clear()
                        next++
                        job.progress(next.toFloat() / times.size)
                    }
                }

                while (next < times.size) {
                    job.check()
                    if (!fed) {
                        val i = codec.dequeueInputBuffer(2_000)
                        if (i >= 0) {
                            val n = source.read(codec.getInputBuffer(i)!!)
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
                    if (o < 0) continue
                    val end = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    if (info.size > 0) {
                        show(info.presentationTimeUs)
                        if (next >= times.size) {
                            codec.releaseOutputBuffer(o, false)
                            break
                        }
                        if (jumpedFor != next && times[next] - info.presentationTimeUs > 3_000_000) {
                            // Far ahead: jump there instead of decoding everything in between.
                            jumpedFor = next
                            codec.releaseOutputBuffer(o, false)
                            codec.flush()
                            source.seek(times[next])
                            fed = false
                            continue
                        }
                        held = o
                    } else codec.releaseOutputBuffer(o, false)
                    if (end) {
                        if (held < 0) throw Fail("CORRUPT_FILE", "no picture at ${times[next]}")
                        show(Long.MAX_VALUE)
                    }
                }
            } catch (e: MediaCodec.CodecException) {
                throw Fail("CORRUPT_FILE", "video decoding failed", e)
            } finally {
                runCatching { codec.stop() }
                codec.release()
            }
        }
    }

    override fun close() {
        surface.release()
        texture.release()
        waiter.quitSafely()
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        EGL14.eglDestroySurface(display, canvas)
        EGL14.eglDestroyContext(display, egl)
        EGL14.eglReleaseThread()
    }

    private companion object {
        // Upside down on purpose: reading pixels back starts at the bottom row.
        const val VERTEX = """
            attribute vec2 aPos;
            varying vec2 vPos;
            void main() { vPos = vec2(aPos.x, -aPos.y); gl_Position = vec4(aPos, 0.0, 1.0); }"""
        const val FRAGMENT = """
            #extension GL_OES_EGL_image_external : require
            precision highp float;
            varying vec2 vPos;
            uniform samplerExternalOES uTex;
            uniform mat4 uMatrix;
            uniform vec2 uScale, uTurn, uPixel, uSize;
            uniform float uTaps, uCorner;
            void main() {
              vec2 at = vPos / uScale;
              if (abs(at.x) > 1.0 || abs(at.y) > 1.0) { gl_FragColor = vec4(0.0); return; }
              vec3 sum = vec3(0.0);
              for (int i = 0; i < 4; i++) {
                if (float(i) >= uTaps) break;
                for (int j = 0; j < 4; j++) {
                  if (float(j) >= uTaps) break;
                  vec2 p = clamp(at + ((vec2(float(i), float(j)) + 0.5) / uTaps - 0.5) * uPixel, -1.0, 1.0);
                  vec2 s = vec2(p.x * uTurn.x - p.y * uTurn.y, p.x * uTurn.y + p.y * uTurn.x);
                  sum += texture2D(uTex, (uMatrix * vec4(s * 0.5 + 0.5, 0.0, 1.0)).xy).rgb;
                }
              }
              float a = 1.0;
              if (uCorner > 0.0) {
                vec2 d = max(abs(vPos * uSize * 0.5) - (uSize * 0.5 - uCorner), 0.0);
                a = clamp(uCorner - length(d) + 0.5, 0.0, 1.0);
              }
              gl_FragColor = vec4(sum / (uTaps * uTaps) * a, a);
            }"""
    }
}

/** Frames of a moving GIF. Android's old reader is still the only one that can jump to a moment. */
@Suppress("DEPRECATION")
class GifFrames(private val movie: Movie, private val size: Int, private val look: Look) : Frames {
    private val whole = Bitmap.createBitmap(movie.width(), movie.height(), Bitmap.Config.ARGB_8888)
    private val from = Canvas(whole)

    override fun read(times: LongArray, job: Job, each: (Int, ByteBuffer) -> Unit) {
        val pixels = Native.buffer(size * size * 4)
        val length = movie.duration().coerceAtLeast(1)
        times.forEachIndexed { i, us ->
            job.check()
            whole.eraseColor(0)
            movie.setTime((us / 1000).toInt() % length)
            movie.draw(from, 0f, 0f)
            val framed = Pictures.frame(whole, size, look)
            pixels.clear()
            framed.copyPixelsToBuffer(pixels)
            framed.recycle()
            pixels.clear()
            each(i, pixels)
            job.progress((i + 1f) / times.size)
        }
    }

    override fun close() = whole.recycle()

    companion object {
        fun open(context: Context, uri: Uri): Movie {
            val movie = context.contentResolver.openInputStream(uri)!!.use { Movie.decodeStream(it) }
            if (movie == null || movie.width() <= 0 || movie.height() <= 0) throw Fail("CORRUPT_FILE", "unreadable GIF")
            return movie
        }
    }
}
