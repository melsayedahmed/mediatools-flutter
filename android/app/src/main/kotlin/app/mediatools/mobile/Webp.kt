package app.mediatools.mobile

import android.graphics.Bitmap
import android.os.Build
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Puts pictures the phone compressed one by one together into a moving WebP, which Android itself can't write. */
class Webp(private val width: Int, private val height: Int) {
    private class Frame(val data: ByteArray, val blend: Boolean, var ms: Int)

    private val frames = mutableListOf<Frame>()

    /** [picture] is a complete WebP; with [blend] it is drawn over what is already there. */
    fun add(picture: ByteArray, blend: Boolean, ms: Int) {
        frames += Frame(imageData(picture), blend, ms)
    }

    /** Show the last picture longer, for when nothing changed. */
    fun hold(ms: Int) {
        frames.last().ms += ms
    }

    val count get() = frames.size

    fun build(): ByteArray {
        val size = 12 + 18 + 14 + frames.sumOf { 24 + it.data.size }
        val b = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(size - 8).put("WEBP".toByteArray())
        b.put("VP8X".toByteArray()).putInt(10).putInt(0x12)  // has transparency, moves
        b.put24(width - 1).put24(height - 1)
        b.put("ANIM".toByteArray()).putInt(6).putInt(0).putShort(0)  // forever
        for (f in frames) {
            b.put("ANMF".toByteArray()).putInt(16 + f.data.size)
            b.put24(0).put24(0).put24(width - 1).put24(height - 1).put24(f.ms)
            b.put(if (f.blend) 0 else 2)
            b.put(f.data)
        }
        return b.array()
    }

    private fun ByteBuffer.put24(v: Int): ByteBuffer = put(v.toByte()).put((v shr 8).toByte()).put((v shr 16).toByte())

    companion object {
        @Suppress("DEPRECATION")
        fun compress(picture: Bitmap, quality: Int): ByteArray = ByteArrayOutputStream(16_384).also {
            picture.compress(if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else Bitmap.CompressFormat.WEBP, quality, it)
        }.toByteArray()

        /** The parts of a WebP that hold the picture: its transparency, if any, and its colours. */
        private fun imageData(file: ByteArray): ByteArray {
            val b = ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN)
            val out = ByteArrayOutputStream(file.size)
            var at = 12
            while (at + 8 <= file.size) {
                val id = String(file, at, 4, Charsets.ISO_8859_1)
                val length = b.getInt(at + 4)
                val whole = 8 + length + (length and 1)
                if (id == "ALPH" || id == "VP8 " || id == "VP8L") out.write(file, at, minOf(whole, file.size - at))
                at += whole
            }
            if (out.size() == 0) throw Fail("PROCESSING_FAILED", "empty WebP frame")
            if (out.size() % 2 == 1) out.write(0)
            return out.toByteArray()
        }
    }
}
