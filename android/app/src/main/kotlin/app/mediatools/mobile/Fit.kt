package app.mediatools.mobile

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram

/** Fit a picture of any shape into a w×h frame, with a blurred copy of itself or a plain colour around it. */
class Fit(private val width: Int, private val height: Int, private val background: String) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(width, height, background)

    private class Program(private val w: Int, private val h: Int, private val background: String) : BaseGlShaderProgram(false, 1) {
        private val draw = GlProgram(VERTEX, DRAW)
        private val blur = GlProgram(VERTEX, BLUR)
        private var sx = 1f
        private var sy = 1f
        private var cx = 1f
        private var cy = 1f

        // The blurred copy is made tiny: a soft picture needs no detail, and it costs almost nothing.
        private val bw = maxOf(16, w / 12)
        private val bh = maxOf(16, h / 12)
        private val tex = IntArray(2)
        private val fbo = IntArray(2)

        init {
            for (p in listOf(draw, blur)) p.setBufferAttribute("aPos", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
            if (background == "blur") for (i in 0..1) {
                tex[i] = GlUtil.createTexture(bw, bh, false)
                fbo[i] = GlUtil.createFboForTexture(tex[i])
            }
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            val picture = inputWidth.toFloat() / inputHeight
            val frame = w.toFloat() / h
            sx = if (picture > frame) 1f else picture / frame
            sy = if (picture > frame) frame / picture else 1f
            cx = if (picture > frame) picture / frame else 1f
            cy = if (picture > frame) 1f else frame / picture
            return Size(w, h)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val target = IntArray(1)
            GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, target, 0)
            if (background == "blur") {
                pass(draw, inputTexId, fbo[0], bw, bh, cx, cy)
                repeat(3) {
                    blur.setFloatsUniform("uStep", floatArrayOf(1.4f / bw, 0f))
                    pass(blur, tex[0], fbo[1], bw, bh, 1f, 1f)
                    blur.setFloatsUniform("uStep", floatArrayOf(0f, 1.4f / bh))
                    pass(blur, tex[1], fbo[0], bw, bh, 1f, 1f)
                }
                pass(draw, tex[0], target[0], w, h, 1f, 1f)
            } else {
                val v = if (background == "white") 1f else 0f
                GLES20.glClearColor(v, v, v, 1f)
                GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            }
            pass(draw, inputTexId, target[0], w, h, sx, sy)
        }

        private fun pass(p: GlProgram, texture: Int, frame: Int, w: Int, h: Int, x: Float, y: Float) {
            GlUtil.focusFramebufferUsingCurrentContext(frame, w, h)
            p.use()
            p.setSamplerTexIdUniform("uTex", texture, 0)
            p.setFloatsUniform("uScale", floatArrayOf(x, y))
            p.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlUtil.checkGlError()
        }

        override fun release() {
            super.release()
            draw.delete()
            blur.delete()
            for (i in 0..1) if (tex[i] != 0) {
                GlUtil.deleteTexture(tex[i])
                GlUtil.deleteFbo(fbo[i])
            }
        }
    }

    private companion object {
        const val VERTEX = """
            attribute vec4 aPos;
            uniform vec2 uScale;
            varying vec2 vTex;
            void main() {
              gl_Position = vec4(aPos.xy * uScale, 0.0, 1.0);
              vTex = aPos.xy * 0.5 + 0.5;
            }"""
        const val DRAW = """
            precision mediump float;
            uniform sampler2D uTex;
            varying vec2 vTex;
            void main() { gl_FragColor = vec4(texture2D(uTex, vTex).rgb, 1.0); }"""
        const val BLUR = """
            precision mediump float;
            uniform sampler2D uTex;
            uniform vec2 uStep;
            varying vec2 vTex;
            void main() {
              vec3 c = texture2D(uTex, vTex).rgb * 0.227;
              c += (texture2D(uTex, vTex + uStep).rgb + texture2D(uTex, vTex - uStep).rgb) * 0.194;
              c += (texture2D(uTex, vTex + 2.0 * uStep).rgb + texture2D(uTex, vTex - 2.0 * uStep).rgb) * 0.121;
              c += (texture2D(uTex, vTex + 3.0 * uStep).rgb + texture2D(uTex, vTex - 3.0 * uStep).rgb) * 0.0715;
              gl_FragColor = vec4(c, 1.0);
            }"""
    }
}
