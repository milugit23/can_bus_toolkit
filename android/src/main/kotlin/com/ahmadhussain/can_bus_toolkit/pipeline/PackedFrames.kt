package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

/**
 * 24-byte little-endian frame records sent to Dart in one byte array per batch:
 * id u32, flags u8 (bit0 ext, bit1 rtr, bit2 err, bit3 tx), dlc u8, reserved u16,
 * timestamp i64 (us since open), data 8 bytes zero-filled. Must match
 * `lib/src/usb/frame_batch_codec.dart`.
 */
object PackedFrames {
    const val RECORD_SIZE = 24
    const val FLAG_EXTENDED = 0x01
    const val FLAG_RTR = 0x02
    const val FLAG_ERROR = 0x04
    const val FLAG_TX = 0x08

    fun write(frame: NativeFrame, buf: ByteArray, offset: Int) {
        putInt(buf, offset, frame.id)
        var flags = 0
        if (frame.isExtended) flags = flags or FLAG_EXTENDED
        if (frame.isRtr) flags = flags or FLAG_RTR
        if (frame.isError) flags = flags or FLAG_ERROR
        if (frame.isTx) flags = flags or FLAG_TX
        buf[offset + 4] = flags.toByte()
        buf[offset + 5] = frame.dlc.toByte()
        buf[offset + 6] = 0
        buf[offset + 7] = 0
        val ts = frame.timestampMicros
        for (i in 0 until 8) buf[offset + 8 + i] = ((ts ushr (8 * i)) and 0xFF).toByte()
        for (i in 0 until 8) buf[offset + 16 + i] = if (i < frame.data.size) frame.data[i] else 0
    }

    fun read(buf: ByteArray, offset: Int): NativeFrame {
        val id = getInt(buf, offset)
        val flags = buf[offset + 4].toInt()
        val dlc = buf[offset + 5].toInt()
        var ts = 0L
        for (i in 0 until 8) ts = ts or ((buf[offset + 8 + i].toLong() and 0xFF) shl (8 * i))
        val rtr = flags and FLAG_RTR != 0
        val error = flags and FLAG_ERROR != 0
        val length = if (rtr) 0 else dlc
        return NativeFrame(
            id = id, data = buf.copyOfRange(offset + 16, offset + 16 + length), dlc = dlc,
            isExtended = flags and FLAG_EXTENDED != 0, isRtr = rtr, isError = error,
            isTx = flags and FLAG_TX != 0, timestampMicros = ts,
        )
    }

    private fun putInt(buf: ByteArray, at: Int, v: Int) {
        for (i in 0 until 4) buf[at + i] = ((v ushr (8 * i)) and 0xFF).toByte()
    }

    private fun getInt(buf: ByteArray, at: Int): Int {
        var v = 0
        for (i in 0 until 4) v = v or ((buf[at + i].toInt() and 0xFF) shl (8 * i))
        return v
    }
}
