package app.mediatools.mobile

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** The C++ part (src/main/cpp): MP3 and GIF encoding and sound processing. */
object Native {
    init {
        System.loadLibrary("mt")
    }

    fun buffer(bytes: Int): ByteBuffer = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())

    external fun mp3Open(rate: Int, channels: Int, kbps: Int): Long
    external fun mp3Encode(handle: Long, pcm: ByteBuffer, frames: Int, out: ByteBuffer, capacity: Int): Int
    external fun mp3Flush(handle: Long, out: ByteBuffer, capacity: Int): Int
    external fun mp3Tag(handle: Long, out: ByteBuffer, capacity: Int): Int
    external fun mp3Close(handle: Long)

    external fun chainOpen(inRate: Int, inChannels: Int, outRate: Int, outChannels: Int, gainDb: Float, limiter: Boolean, highpass: Boolean, denoiseDb: Float): Long
    external fun chainWrite(handle: Long, pcm: ByteBuffer, offset: Int, frames: Int)
    external fun chainFinish(handle: Long)
    external fun chainRead(handle: Long, out: ByteBuffer, capacity: Int): Int
    external fun chainClose(handle: Long)

    external fun loudOpen(rate: Int, channels: Int): Long
    external fun loudWrite(handle: Long, pcm: ByteBuffer, offset: Int, frames: Int)
    external fun loudClose(handle: Long): DoubleArray

    external fun gifOpen(fd: Int, width: Int, height: Int, loop: Boolean): Long
    external fun gifAdd(handle: Long, rgba: ByteBuffer, delay: Int): Boolean
    external fun gifClose(handle: Long): Boolean

    external fun keepChanges(current: ByteBuffer, shown: ByteBuffer, width: Int, height: Int, tolerance: Int): Float
}
