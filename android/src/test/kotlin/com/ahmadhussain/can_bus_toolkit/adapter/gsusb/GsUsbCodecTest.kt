package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.CanErrors
import com.ahmadhussain.can_bus_toolkit.model.ErrorCounters
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class GsUsbCodecTest {
    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    @Test
    fun structs() {
        assertContentEquals(bytes(0xEF, 0xBE, 0, 0), GsUsbCodec.hostConfig())
        assertContentEquals(bytes(1, 0, 0, 0, 0x10, 0, 0, 0), GsUsbCodec.mode(GsUsbCodec.MODE_START, 0x10))
        assertContentEquals(
            bytes(6, 0, 0, 0, 7, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 6, 0, 0, 0),
            GsUsbCodec.bitTiming(BitTiming(6, 7, 2, 1, 6)),
        )
        val cfg = GsUsbCodec.parseDeviceConfig(deviceConfigBytes(icount = 1))
        assertEquals(GsUsbCodec.DeviceConfig(channelCount = 2, swVersion = 2, hwVersion = 1), cfg)
        val bt = GsUsbCodec.parseBtConst(btConstBytes(0x13))
        assertEquals(0x13, bt.features)
        assertEquals(CANDLELIGHT_TIMING, bt.timing)
        assertFailsWith<IllegalArgumentException> { GsUsbCodec.parseDeviceConfig(ByteArray(11)) }
        assertFailsWith<IllegalArgumentException> { GsUsbCodec.parseBtConst(ByteArray(39)) }
    }

    @Test
    fun encodeFrame_layoutAndFlags() {
        val std = GsUsbCodec.encodeFrame(NativeFrame(0x123, bytes(0xAA, 0xBB)), echoId = 3)
        assertEquals(20, std.size)
        assertContentEquals(bytes(3, 0, 0, 0, 0x23, 0x01, 0, 0, 2, 0, 0, 0, 0xAA, 0xBB, 0, 0, 0, 0, 0, 0), std)
        val ext = GsUsbCodec.encodeFrame(NativeFrame(0x18DAF110, ByteArray(0), isExtended = true), echoId = 0)
        assertContentEquals(bytes(0x10, 0xF1, 0xDA, 0x98), ext.copyOfRange(4, 8))
        val rtr = GsUsbCodec.encodeFrame(NativeFrame(0x1, ByteArray(0), dlc = 8, isRtr = true), echoId = 0)
        assertContentEquals(bytes(0x01, 0, 0, 0x40), rtr.copyOfRange(4, 8))
        assertEquals(8, rtr[8].toInt())
        assertFailsWith<IllegalArgumentException> {
            GsUsbCodec.encodeFrame(NativeFrame(4, ByteArray(0), isError = true), 0)
        }
    }

    @Test
    fun decodeFrame_withAndWithoutTimestamp() {
        val raw = hostFrame(-1, 0x7E8, 3, bytes(3, 0x41, 0x0C), ts = 0xFFFFFFF0L)
        val f = GsUsbCodec.decodeFrame(raw, 0, withTimestamp = true)
        assertEquals(-1, f.echoId)
        assertEquals(0xFFFFFFF0L, f.timestampUs)
        assertEquals(3, f.dlc)
        val padded = ByteArray(4) + hostFrame(5, 0x100, 1, bytes(9))
        val g = GsUsbCodec.decodeFrame(padded, 4, withTimestamp = false)
        assertEquals(5, g.echoId)
        assertNull(g.timestampUs)
        assertFailsWith<IllegalArgumentException> { GsUsbCodec.decodeFrame(ByteArray(23), 0, true) }
    }

    @Test
    fun toNative_kinds() {
        val rx = GsUsbCodec.toNative(GsUsbCodec.decodeFrame(hostFrame(-1, 0x7E8, 2, bytes(1, 2)), 0, false), 10)!!
        assertEquals(0x7E8, rx.id)
        assertFalse(rx.isTx)
        assertContentEquals(bytes(1, 2), rx.data)
        val ext = GsUsbCodec.toNative(
            GsUsbCodec.decodeFrame(hostFrame(-1, 0x18DAF110 or GsUsbCodec.CAN_EFF_FLAG, 0, ByteArray(0)), 0, false), 0,
        )!!
        assertTrue(ext.isExtended)
        assertEquals(0x18DAF110, ext.id)
        val rtr = GsUsbCodec.toNative(GsUsbCodec.decodeFrame(hostFrame(-1, 0x5 or GsUsbCodec.CAN_RTR_FLAG, 4, ByteArray(0)), 0, false), 0)!!
        assertTrue(rtr.isRtr)
        assertEquals(4, rtr.dlc)
        val err = GsUsbCodec.toNative(GsUsbCodec.decodeFrame(hostFrame(-1, 0x20000004, 8, ByteArray(8)), 0, false), 0)!!
        assertTrue(err.isError)
        assertEquals(4, err.id)
        val tx = GsUsbCodec.toNative(GsUsbCodec.decodeFrame(hostFrame(2, 0x10, 0, ByteArray(0)), 0, false), 0)!!
        assertTrue(tx.isTx)
        val bigDlc = GsUsbCodec.toNative(GsUsbCodec.decodeFrame(hostFrame(-1, 0x10, 15, ByteArray(8)), 0, false), 0)!!
        assertEquals(8, bigDlc.dlc)
    }

    @Test
    fun stateFromError() {
        fun err(id: Int, crtl: Int = 0, tx: Int = 0, rx: Int = 0) =
            NativeFrame(id, bytes(0, crtl, 0, 0, 0, 0, tx, rx), dlc = 8, isError = true)
        assertEquals(BusState.BUS_OFF to null, GsUsbCodec.stateFromError(err(CanErrors.BUSOFF)))
        assertEquals(
            BusState.ERROR_PASSIVE to ErrorCounters(tx = 130, rx = 2),
            GsUsbCodec.stateFromError(err(CanErrors.CRTL or CanErrors.CNT, CanErrors.CRTL_TX_PASSIVE, 130, 2)),
        )
        assertEquals(BusState.ERROR_WARNING, GsUsbCodec.stateFromError(err(CanErrors.CRTL, CanErrors.CRTL_RX_WARNING))?.first)
        assertEquals(BusState.ACTIVE, GsUsbCodec.stateFromError(err(CanErrors.CRTL, CanErrors.CRTL_ACTIVE))?.first)
        assertNull(GsUsbCodec.stateFromError(err(CanErrors.CRTL, CanErrors.CRTL_RX_OVERFLOW)))
        assertNull(GsUsbCodec.stateFromError(err(0x08)))
        assertNull(GsUsbCodec.stateFromError(NativeFrame(1, ByteArray(0))))
        assertNull(GsUsbCodec.stateFromError(NativeFrame(CanErrors.CRTL or CanErrors.CNT, ByteArray(0), isError = true)))
    }

    @Test
    fun frameAssembler_reassemblesAcrossReads() {
        val asm = GsUsbCodec.FrameAssembler(20)
        val a = hostFrame(-1, 1, 0, ByteArray(0))
        val b = hostFrame(-1, 2, 0, ByteArray(0))
        val stream = a + b
        val seen = mutableListOf<Int>()
        val collect: (ByteArray, Int) -> Unit = { buf, off -> seen += GsUsbCodec.decodeFrame(buf, off, false).canId }
        asm.feed(stream.copyOfRange(0, 7), 7, collect)
        asm.feed(stream.copyOfRange(7, 13), 6, collect)
        assertTrue(seen.isEmpty())
        val rest = stream.copyOfRange(13, 40)
        asm.feed(rest, rest.size, collect)
        assertEquals(listOf(1, 2), seen)
        asm.feed(stream, 40, collect)
        assertEquals(listOf(1, 2, 1, 2), seen)
        asm.feed(stream, 30, collect)
        asm.reset()
        asm.feed(stream, 20, collect)
        assertEquals(listOf(1, 2, 1, 2, 1, 1), seen)
    }

    @Test
    fun echoIdPool() {
        val pool = GsUsbCodec.EchoIdPool(size = 2)
        val f = NativeFrame(1, ByteArray(0))
        assertEquals(0, pool.acquire(f))
        assertEquals(1, pool.acquire(f))
        assertNull(pool.acquire(f))
        assertEquals(2, pool.inFlightCount())
        assertEquals(f, pool.release(1))
        assertNull(pool.release(1))
        assertNull(pool.release(-1))
        assertNull(pool.release(5))
        assertEquals(1, pool.acquire(f))
        pool.clear()
        assertEquals(0, pool.inFlightCount())
    }

    @Test
    fun wrappingMicros() {
        val w = WrappingMicros()
        assertEquals(0xFFFFFF00L, w.extend(0xFFFFFF00L))
        assertEquals(0x100000010L, w.extend(0x10))
        assertEquals(0x100000020L, w.extend(0x20))
        // Small backwards jitter is not a wrap.
        assertEquals(0x100000018L, w.extend(0x18))
    }
}
