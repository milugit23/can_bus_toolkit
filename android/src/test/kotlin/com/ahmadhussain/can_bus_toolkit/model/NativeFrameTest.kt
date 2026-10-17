package com.ahmadhussain.can_bus_toolkit.model

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotEquals

internal class NativeFrameTest {
    @Test
    fun validation() {
        assertFailsWith<IllegalArgumentException> { NativeFrame(0x800, ByteArray(0)) }
        assertFailsWith<IllegalArgumentException> { NativeFrame(-1, ByteArray(0)) }
        assertFailsWith<IllegalArgumentException> { NativeFrame(0x20000000, ByteArray(0), isExtended = true) }
        assertFailsWith<IllegalArgumentException> { NativeFrame(1, ByteArray(9)) }
        assertFailsWith<IllegalArgumentException> { NativeFrame(1, ByteArray(0), dlc = 9, isRtr = true) }
        NativeFrame(0x1FFFFFFF, ByteArray(0), isExtended = true)
        NativeFrame(0x7FFFFFFF, ByteArray(8), isError = true)
    }

    @Test
    fun toStringAndEquality() {
        assertEquals("123#DEAD", NativeFrame(0x123, byteArrayOf(0xDE.toByte(), 0xAD.toByte())).toString())
        assertEquals("00000123#R4", NativeFrame(0x123, ByteArray(0), dlc = 4, isExtended = true, isRtr = true).toString())
        assertEquals("ERR 00000004#00", NativeFrame(4, byteArrayOf(0), isError = true).toString())
        val a = NativeFrame(1, byteArrayOf(1))
        assertEquals(a, NativeFrame(1, byteArrayOf(1)))
        assertEquals(a.hashCode(), NativeFrame(1, byteArrayOf(1)).hashCode())
        assertNotEquals(a, a.copy(isTx = true))
        assertNotEquals(a, a.copy(timestampMicros = 5))
        assertNotEquals<Any>(a, "1#01")
        assertEquals(5, a.copy(timestampMicros = 5).timestampMicros)
    }

    @Test
    fun errorFrameBuilders() {
        val overflow = CanErrors.rxOverflow(7)
        assertEquals(CanErrors.CRTL, overflow.id)
        assertEquals(CanErrors.CRTL_RX_OVERFLOW, overflow.data[1].toInt())
        assertEquals(7, overflow.timestampMicros)
        val rxWarn = CanErrors.stateChange(BusState.ERROR_WARNING, ErrorCounters(tx = 1, rx = 100), 0)
        assertEquals(CanErrors.CRTL_RX_WARNING, rxWarn.data[1].toInt())
        val txWarn = CanErrors.stateChange(BusState.ERROR_WARNING, ErrorCounters(tx = 100, rx = 1), 0)
        assertEquals(CanErrors.CRTL_TX_WARNING, txWarn.data[1].toInt())
        val rxPassive = CanErrors.stateChange(BusState.ERROR_PASSIVE, ErrorCounters(tx = 0, rx = 300), 0)
        assertEquals(CanErrors.CRTL_RX_PASSIVE, rxPassive.data[1].toInt())
        assertEquals(255, rxPassive.data[7].toInt() and 0xFF)
        val noCounters = CanErrors.stateChange(BusState.BUS_OFF, null, 0)
        assertEquals(CanErrors.BUSOFF, noCounters.id)
        assertEquals(0, CanErrors.stateChange(BusState.CONNECTING, null, 0).data[1].toInt())
    }

    @Test
    fun configAndCapabilities() {
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { NativeConfig(1).validate() }.code)
        val caps = Capabilities.forType(AdapterType.SLCAN).copy(bitrates = listOf(500000))
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { caps.check(NativeConfig(250000)) }.code)
        val noListen = caps.copy(listenOnly = false)
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { noListen.check(NativeConfig(500000, listenOnly = true)) }.code)
        caps.check(NativeConfig(500000, listenOnly = true))
    }
}
