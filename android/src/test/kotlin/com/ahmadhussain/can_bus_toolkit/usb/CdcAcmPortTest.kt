package com.ahmadhussain.can_bus_toolkit.usb

import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.bulk
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.iface
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.interrupt
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class CdcAcmPortTest {

    private val standardLayout = listOf(
        iface(0, 0x02, 0x02, interrupt(0x83)),
        iface(1, 0x0A, 0, bulk(0x81), bulk(0x01)),
    )

    @Test
    fun findLayout_twoInterfaceCdc() {
        val layout = CdcAcmPort.findLayout(standardLayout)
        assertEquals(CdcAcmLayout(0, 1, 0x81, 0x01, 64), layout)
    }

    @Test
    fun findLayout_compositeDevicePicksControlBeforeData() {
        val interfaces = listOf(
            iface(0, 0xFF, 0, bulk(0x82), bulk(0x02)),
            iface(1, 0x02, 0x02, interrupt(0x84)),
            iface(2, 0x0A, 0, bulk(0x85, 512), bulk(0x05, 512)),
        )
        assertEquals(CdcAcmLayout(1, 2, 0x85, 0x05, 512), CdcAcmPort.findLayout(interfaces))
    }

    @Test
    fun findLayout_dataOnlyAndSingleInterface() {
        val dataOnly = listOf(iface(3, 0x0A, 0, bulk(0x81), bulk(0x01)))
        assertEquals(CdcAcmLayout(3, 3, 0x81, 0x01, 64), CdcAcmPort.findLayout(dataOnly))
        val single = listOf(iface(0, 0xFF, 0, interrupt(0x83), bulk(0x81), bulk(0x02)))
        assertEquals(CdcAcmLayout(0, 0, 0x81, 0x02, 64), CdcAcmPort.findLayout(single))
        val controlAfterData = listOf(
            iface(0, 0x0A, 0, bulk(0x81), bulk(0x01)),
            iface(1, 0x02, 0x02, interrupt(0x83)),
        )
        assertEquals(1, CdcAcmPort.findLayout(controlAfterData)?.controlInterface)
    }

    @Test
    fun findLayout_noBulkPair() {
        assertNull(CdcAcmPort.findLayout(emptyList()))
        assertNull(CdcAcmPort.findLayout(listOf(iface(0, 0x0A, 0, bulk(0x81)))))
        assertNull(CdcAcmPort.findLayout(listOf(iface(0, 0x02, 0x02, interrupt(0x83)))))
    }

    @Test
    fun lineCoding_115200_8N1() {
        val coding = CdcAcmPort.lineCoding(115200, 8, CdcAcmPort.StopBits.ONE, CdcAcmPort.Parity.NONE)
        assertContentEquals(byteArrayOf(0x00, 0xC2.toByte(), 0x01, 0x00, 0, 0, 8), coding)
        val other = CdcAcmPort.lineCoding(0x01020304, 7, CdcAcmPort.StopBits.TWO, CdcAcmPort.Parity.EVEN)
        assertContentEquals(byteArrayOf(4, 3, 2, 1, 2, 2, 7), other)
        assertFailsWith<IllegalArgumentException> {
            CdcAcmPort.lineCoding(0, 8, CdcAcmPort.StopBits.ONE, CdcAcmPort.Parity.NONE)
        }
        assertFailsWith<IllegalArgumentException> {
            CdcAcmPort.lineCoding(9600, 9, CdcAcmPort.StopBits.ONE, CdcAcmPort.Parity.NONE)
        }
    }

    @Test
    fun open_claimsInterfacesAndSetsLineCoding() {
        val io = FakeUsbIo(standardLayout)
        val port = CdcAcmPort.open(io)
        assertEquals(listOf(0, 1), io.claimed)
        val c = io.controls.single()
        assertEquals(0x21, c.requestType)
        assertEquals(0x20, c.request)
        assertEquals(0, c.index)
        assertContentEquals(CdcAcmPort.lineCoding(115200, 8, CdcAcmPort.StopBits.ONE, CdcAcmPort.Parity.NONE), c.data)
        assertEquals(1, port.layout.dataInterface)
    }

    @Test
    fun open_singleInterfaceClaimsOnce() {
        val io = FakeUsbIo(listOf(iface(0, 0xFF, 0, bulk(0x81), bulk(0x01))))
        CdcAcmPort.open(io)
        assertEquals(listOf(0), io.claimed)
    }

    @Test
    fun open_failuresCloseTheConnection() {
        val noCdc = FakeUsbIo(emptyList())
        assertEquals(ErrorCode.UNSUPPORTED, assertFailsWith<ToolkitException> { CdcAcmPort.open(noCdc) }.code)
        assertTrue(noCdc.isClosed)

        val claimFails = FakeUsbIo(standardLayout).apply { claimResult = false }
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { CdcAcmPort.open(claimFails) }.code)
        assertTrue(claimFails.isClosed)

        val controlFails = FakeUsbIo(standardLayout).apply { controlResult = { -1 } }
        assertFailsWith<ToolkitException> { CdcAcmPort.open(controlFails) }
        assertTrue(controlFails.isClosed)
    }

    @Test
    fun setControlLines_encodesDtrRts() {
        val io = FakeUsbIo(standardLayout)
        val port = CdcAcmPort.open(io)
        port.setControlLines(dtr = true, rts = false)
        port.setControlLines(dtr = true, rts = true)
        port.setControlLines(dtr = false, rts = true)
        assertEquals(listOf(1, 3, 2), io.controls.drop(1).map { it.value })
        assertTrue(io.controls.drop(1).all { it.request == 0x22 && it.data == null })
        io.controlResult = { -1 }
        assertFailsWith<ToolkitException> { port.setControlLines(dtr = false, rts = false) }
    }

    @Test
    fun write_loopsUntilAllBytesAreSent() {
        val io = FakeUsbIo(standardLayout).apply { writeLimit = 3 }
        val port = CdcAcmPort.open(io)
        port.write("S6\rO\r".toByteArray())
        val chunks = io.writes(0x01)
        assertEquals(listOf("S6\r", "O\r"), chunks.map { String(it) })
    }

    @Test
    fun write_failureThrowsIo() {
        val io = FakeUsbIo(standardLayout).apply { writeLimit = -1 }
        val port = CdcAcmPort.open(io)
        val e = assertFailsWith<ToolkitException> { port.write(byteArrayOf(1)) }
        assertEquals(ErrorCode.IO, e.code)
    }

    @Test
    fun read_returnsChunksAndTimeouts() {
        val io = FakeUsbIo(standardLayout)
        val port = CdcAcmPort.open(io)
        io.enqueueIn(0x81, "t1232".toByteArray(), "AABB\r".toByteArray())
        val buf = ByteArray(64)
        assertEquals(5, port.read(buf, 10))
        assertEquals("t1232", String(buf, 0, 5))
        assertEquals(5, port.read(buf, 10))
        assertEquals(-1, port.read(buf, 1))
        port.close()
        assertTrue(io.isClosed)
    }

    @Test
    fun read_partialChunkIsKeptForNextRead() {
        val io = FakeUsbIo(standardLayout)
        val port = CdcAcmPort.open(io)
        io.enqueueIn(0x81, "ABCDEF".toByteArray())
        val small = ByteArray(4)
        assertEquals(4, port.read(small, 10))
        assertEquals(2, port.read(small, 10))
        assertEquals("EF", String(small, 0, 2))
    }
}
