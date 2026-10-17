package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** candleLight on STM32F072: 48 MHz CAN clock. */
internal val CANDLELIGHT_TIMING = BitTimingConst(
    fclk = 48_000_000, tseg1Min = 1, tseg1Max = 16, tseg2Min = 1, tseg2Max = 8,
    sjwMax = 4, brpMin = 1, brpMax = 1024, brpInc = 1,
)

internal fun btConstBytes(features: Int, t: BitTimingConst = CANDLELIGHT_TIMING): ByteArray =
    ByteBuffer.allocate(40).order(ByteOrder.LITTLE_ENDIAN).apply {
        putInt(features); putInt(t.fclk); putInt(t.tseg1Min); putInt(t.tseg1Max); putInt(t.tseg2Min)
        putInt(t.tseg2Max); putInt(t.sjwMax); putInt(t.brpMin); putInt(t.brpMax); putInt(t.brpInc)
    }.array()

internal fun deviceConfigBytes(icount: Int = 0): ByteArray =
    ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).apply {
        put(0); put(0); put(0); put(icount.toByte()); putInt(2); putInt(1)
    }.array()

internal fun hostFrame(echoId: Int, canId: Int, dlc: Int, data: ByteArray, flags: Int = 0, ts: Long? = null): ByteArray {
    val size = if (ts == null) 20 else 24
    val b = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
    b.putInt(echoId).putInt(canId).put(dlc.toByte()).put(0).put(flags.toByte()).put(0)
    b.put(data.copyOf(8))
    if (ts != null) b.putInt(ts.toInt())
    return b.array()
}
