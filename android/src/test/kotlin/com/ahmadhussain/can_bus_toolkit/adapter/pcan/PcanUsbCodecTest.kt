package com.ahmadhussain.can_bus_toolkit.adapter.pcan

import com.ahmadhussain.can_bus_toolkit.adapter.pcan.PcanUsbCodec.Record
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class PcanUsbCodecTest {

    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    /** RX packet: message type, record count, records. Padded to 64 bytes like the device. */
    private fun packet(count: Int, vararg body: Int): Pair<ByteArray, Int> {
        val buf = ByteArray(64)
        buf[0] = 0x02
        buf[1] = count.toByte()
        body.forEachIndexed { i, b -> buf[2 + i] = b.toByte() }
        return buf to 2 + body.size
    }

    private fun std(id: Int): IntArray = intArrayOf((id shl 5) and 0xFF, (id shl 5) shr 8)

    private fun decode(p: Pair<ByteArray, Int>) = PcanUsbCodec.decodeRx(p.first, p.second)

    // --- commands --------------------------------------------------------------------

    @Test
    fun bitrateTable_matchesReferenceForAllRates() {
        val expected = mapOf(
            10000 to (0x3A to 0x31), 20000 to (0x3A to 0x18), 50000 to (0x3A to 0x09),
            100000 to (0x3A to 0x04), 125000 to (0x3A to 0x03), 250000 to (0x3A to 0x01),
            500000 to (0x3A to 0x00), 800000 to (0x16 to 0x00), 1000000 to (0x14 to 0x00),
        )
        for ((rate, btr) in expected) {
            val cmd = PcanUsbCodec.bitrateCommand(rate)
            assertEquals(16, cmd.size)
            assertContentEquals(bytes(0x01, 0x02, btr.first, btr.second, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), cmd, "$rate")
        }
        assertFailsWith<IllegalArgumentException> { PcanUsbCodec.bitrateCommand(33333) }
    }

    @Test
    fun controlCommands() {
        assertContentEquals(bytes(0x03, 0x02, 1), PcanUsbCodec.busCommand(true).copyOf(3))
        assertContentEquals(bytes(0x03, 0x02, 0), PcanUsbCodec.busCommand(false).copyOf(3))
        assertContentEquals(bytes(0x03, 0x03, 1), PcanUsbCodec.silentCommand(true).copyOf(3))
        assertContentEquals(bytes(0x03, 0x03, 0), PcanUsbCodec.silentCommand(false).copyOf(3))
        assertContentEquals(bytes(0x0A, 0x02, 0), PcanUsbCodec.extVccCommand(false).copyOf(3))
        assertContentEquals(bytes(0x0A, 0x02, 1), PcanUsbCodec.extVccCommand(true).copyOf(3))
        assertContentEquals(bytes(0x0B, 0x02, 0x06), PcanUsbCodec.errorReportCommand().copyOf(3))
        assertFailsWith<IllegalArgumentException> { PcanUsbCodec.command(1, 1, ByteArray(15)) }
    }

    // --- TX --------------------------------------------------------------------------

    @Test
    fun encodeTx_standard() {
        val p = PcanUsbCodec.encodeTx(NativeFrame(0x123, bytes(0xDE, 0xAD)), counter = 0x1FF)
        assertEquals(64, p.size)
        assertContentEquals(bytes(0x02, 0x01, 0x02, 0x60, 0x24, 0xDE, 0xAD, 0), p.copyOf(8))
        assertEquals(0xFF.toByte(), p[63])
    }

    @Test
    fun encodeTx_extendedAndRemote() {
        val ext = PcanUsbCodec.encodeTx(NativeFrame(0x18DAF110, bytes(1), isExtended = true), counter = 7)
        // 0x18DAF110 << 3 = 0xC6D78880
        assertContentEquals(bytes(0x02, 0x01, 0x21, 0x80, 0x88, 0xD7, 0xC6, 0x01), ext.copyOf(8))
        assertEquals(7, ext[63].toInt())
        val rtr = PcanUsbCodec.encodeTx(NativeFrame(0x7DF, ByteArray(0), dlc = 8, isRtr = true), counter = 0)
        assertContentEquals(bytes(0x02, 0x01, 0x18, 0xE0, 0xFB, 0x00), rtr.copyOf(6))
        assertFailsWith<IllegalArgumentException> {
            PcanUsbCodec.encodeTx(NativeFrame(4, ByteArray(0), isError = true), 0)
        }
    }

    @Test
    fun encodeTx_roundTripsThroughDecoder() {
        val frames = listOf(
            NativeFrame(0x7FF, ByteArray(8) { it.toByte() }),
            NativeFrame(0, ByteArray(0)),
            NativeFrame(0x1FFFFFFF, bytes(9, 8, 7), isExtended = true),
        )
        for (f in frames) {
            val tx = PcanUsbCodec.encodeTx(f, 0)
            // Turn the TX record into an RX record by inserting a 2-byte timestamp after the ID.
            val idLen = if (f.isExtended) 4 else 2
            val rx = ByteArray(64)
            rx[1] = 1
            rx[2] = tx[2]
            tx.copyInto(rx, 3, 3, 3 + idLen)
            tx.copyInto(rx, 3 + idLen + 2, 3 + idLen, 3 + idLen + f.dlc)
            val d = PcanUsbCodec.decodeRx(rx, 64).records.single() as Record.Data
            assertEquals(f.id, d.id)
            assertEquals(f.isExtended, d.isExtended)
            assertContentEquals(f.data, d.data)
        }
    }

    // --- RX data records ---------------------------------------------------------------

    @Test
    fun decode_singleStandardFrame() {
        val p = decode(packet(1, 0x84, *std(0x7E8), 0x34, 0x12, 0x03, 0x41, 0x0D, 0x32))
        assertFalse(p.truncated)
        val d = p.records.single() as Record.Data
        assertEquals(0x7E8, d.id)
        assertFalse(d.isExtended)
        assertEquals(4, d.dlc)
        assertContentEquals(bytes(0x03, 0x41, 0x0D, 0x32), d.data)
        assertEquals(0x1234, d.ts16)
    }

    @Test
    fun decode_timestampWithoutFlagStillConsumed() {
        val p = decode(packet(1, 0x01, *std(0x100), 0x00, 0x10, 0xAB))
        val d = p.records.single() as Record.Data
        assertContentEquals(bytes(0xAB), d.data)
        assertEquals(0x1000, d.ts16)
    }

    @Test
    fun decode_laterRecordsUseOneByteTimestampWithCarry() {
        val p = decode(
            packet(
                3,
                0x80, *std(0x001), 0xF0, 0x12,
                0x80, *std(0x002), 0xF8,
                0x80, *std(0x003), 0x05,
            ),
        )
        assertEquals(listOf(0x12F0, 0x12F8, 0x1305), p.records.map { (it as Record.Data).ts16 })
        assertEquals(listOf(1, 2, 3), p.records.map { (it as Record.Data).id })
    }

    @Test
    fun decode_extendedFrame() {
        // 0x18DAF110 << 3 = 0xC6D78880, little-endian
        val p = decode(packet(1, 0xA2, 0x80, 0x88, 0xD7, 0xC6, 0x00, 0x00, 0x02, 0x10))
        val d = p.records.single() as Record.Data
        assertTrue(d.isExtended)
        assertEquals(0x18DAF110, d.id)
        assertContentEquals(bytes(0x02, 0x10), d.data)
    }

    @Test
    fun decode_remoteFrameDoesNotConsumeDataBytes() {
        // RTR with DLC 8 followed by a normal frame. The reference skipped 8 bytes here.
        val p = decode(
            packet(
                2,
                0x98, *std(0x123), 0x00, 0x00,
                0x01, *std(0x456), 0x10, 0x77,
            ),
        )
        assertFalse(p.truncated)
        val rtr = p.records[0] as Record.Data
        assertTrue(rtr.isRtr)
        assertEquals(8, rtr.dlc)
        assertEquals(0, rtr.data.size)
        val next = p.records[1] as Record.Data
        assertEquals(0x456, next.id)
        assertContentEquals(bytes(0x77), next.data)
    }

    @Test
    fun decode_dlcAbove8IsClampedButSkipsRawLength() {
        val body = intArrayOf(0x0A, *std(0x10), 0, 0) + IntArray(10) { it } + intArrayOf(0x00, *std(0x11), 0x01)
        val p = decode(packet(2, *body))
        val first = p.records[0] as Record.Data
        assertEquals(8, first.dlc)
        assertEquals(8, first.data.size)
        assertEquals(0x11, (p.records[1] as Record.Data).id)
    }

    @Test
    fun decode_selfReceivedFrameSkipsWriterByte() {
        val raw = (0x100 shl 5) or 0x01
        val p = decode(packet(2, 0x01, raw and 0xFF, raw shr 8, 0, 0, 0x55, 0x80, 0x00, *std(0x200), 0x01))
        assertEquals(listOf(0x100, 0x200), p.records.map { (it as Record.Data).id })
    }

    // --- RX status records -------------------------------------------------------------

    @Test
    fun decode_statusRecords() {
        val p = decode(
            packet(
                5,
                0x40, 0x01, 0x08,                         // ERROR, flags BUS_HEAVY, no payload
                0x43, 0x05, 0x00, 0x00, 0x05, 0x81,       // BUSEVT: rx=5, tx=0x81
                0x41, 0x03, 0x00, 0x2A,                   // BUSLOAD (consumes 1 byte)
                0x42, 0x02, 0x00, 0x11, 0x22,             // ANALOG (consumes 2 bytes)
                0x42, 0x04, 0x00, 0x34, 0x12,             // TS sync 0x1234
            ),
        )
        assertFalse(p.truncated)
        assertEquals(Record.Error(0x08, null), p.records[0])
        assertEquals(Record.BusEvent(rxErrors = 5, txErrors = 0x81, ts16 = null), p.records[1])
        assertEquals(Record.BusLoad(42), p.records[2])
        assertEquals(Record.Other(0x02, 0x00), p.records[3])
        assertEquals(Record.TimeSync(0x1234), p.records[4])
    }

    @Test
    fun decode_statusWithTimestampSharesTimestampIndex() {
        val p = decode(
            packet(
                2,
                0xC0, 0x01, 0x10, 0x00, 0x20,             // ERROR BUS_OFF, ts16 0x2000
                0x01, *std(0x10), 0x05, 0x99,             // data: ts8 0x05 -> 0x2005
            ),
        )
        assertEquals(Record.Error(0x10, 0x2000), p.records[0])
        assertEquals(0x2005, (p.records[1] as Record.Data).ts16)
    }

    @Test
    fun decode_busEventWithReservedNumberOrShortPayload() {
        val p = decode(packet(2, 0x43, 0x05, 0x01, 1, 2, 3, 0x42, 0x05, 0x80, 1, 2))
        assertEquals(Record.Other(0x05, 0x01), p.records[0])
        assertEquals(Record.Other(0x05, 0x80), p.records[1])
    }

    @Test
    fun decode_unknownFunctionSkipsDlc() {
        val p = decode(packet(2, 0x42, 0x09, 0x00, 0xEE, 0xEE, 0x00, *std(0x7), 0x00, 0x00))
        assertEquals(Record.Other(0x09, 0x00), p.records[0])
        assertEquals(0x7, (p.records[1] as Record.Data).id)
    }

    // --- malformed input -----------------------------------------------------------------

    @Test
    fun decode_shortPackets() {
        assertTrue(PcanUsbCodec.decodeRx(ByteArray(1), 1).truncated)
        assertFalse(PcanUsbCodec.decodeRx(ByteArray(0), 0).truncated)
        assertEquals(0, PcanUsbCodec.decodeRx(bytes(0x02, 0x00), 2).records.size)
    }

    @Test
    fun decode_recordCountLargerThanContent() {
        val p = decode(packet(3, 0x01, *std(0x10), 0x00, 0x00, 0x11))
        assertTrue(p.truncated)
        assertEquals(1, p.records.size)
    }

    @Test
    fun decode_truncatedInEveryField() {
        val cases = listOf(
            intArrayOf(0x01, 0x00),                        // standard ID cut
            intArrayOf(0x21, 0, 0, 0),                     // extended ID cut
            intArrayOf(0x01, *std(1)),                     // timestamp cut
            intArrayOf(0x04, *std(1), 0, 0, 1, 2),         // data cut
            intArrayOf(0x40, 0x01),                        // status function/number cut
            intArrayOf(0xC0, 0x01, 0x00, 0x01),            // status timestamp cut
            intArrayOf(0x42, 0x05, 0x00, 0x01),            // status payload cut
            intArrayOf(0x40, 0x04, 0x00),                  // TS sync without its word
        )
        for (body in cases) {
            val buf = ByteArray(2 + body.size)
            buf[1] = 1
            body.forEachIndexed { i, b -> buf[2 + i] = b.toByte() }
            val p = PcanUsbCodec.decodeRx(buf, buf.size)
            assertTrue(p.truncated, body.joinToString())
            assertTrue(p.records.isEmpty(), body.joinToString())
        }
    }

    @Test
    fun decode_secondRecordTimestampCut() {
        val buf = ByteArray(7 + 3)
        val body = intArrayOf(0x00, *std(1), 0x00, 0x10, 0x00, *std(2))
        buf[1] = 2
        body.forEachIndexed { i, b -> buf[2 + i] = b.toByte() }
        val p = PcanUsbCodec.decodeRx(buf, 2 + body.size)
        assertTrue(p.truncated)
        assertEquals(1, p.records.size)
    }

    @Test
    fun decode_lengthBeyondBufferIsBounded() {
        val p = PcanUsbCodec.decodeRx(bytes(0x02, 0x05, 0x01), 1000)
        assertTrue(p.truncated)
    }

    @Test
    fun decode_garbageNeverThrows() {
        val rnd = java.util.Random(42)
        repeat(2000) {
            val buf = ByteArray(64).also { rnd.nextBytes(it) }
            PcanUsbCodec.decodeRx(buf, rnd.nextInt(65))
        }
    }

    @Test
    fun decode_recordsAreSelfContainedPerUsbRead() {
        // A cut packet is reported as truncated and the next read decodes normally.
        val full = packet(1, 0x82, *std(0x321), 0x00, 0x00, 0xAA, 0xBB)
        val first = PcanUsbCodec.decodeRx(full.first, 6)
        assertTrue(first.truncated)
        val next = decode(full)
        assertEquals(0x321, (next.records.single() as Record.Data).id)
        assertNull((PcanUsbCodec.decodeRx(bytes(2, 1, 0x40, 0x01, 0x04), 5).records.single() as Record.Error).ts16)
        assertIs<Record.Error>(PcanUsbCodec.decodeRx(bytes(2, 1, 0x40, 0x01, 0x04), 5).records.single())
    }
}

internal class PcanTimestampTrackerTest {
    private val tickNanos = 44739243.0 / (1 shl 20) * 1000

    @Test
    fun ticksToMicros() {
        assertEquals(0, PcanTimestampTracker.ticksToMicros(0))
        assertEquals(42, PcanTimestampTracker.ticksToMicros(1))
        assertEquals(426666, PcanTimestampTracker.ticksToMicros(10000))
        // No overflow for multi-year tick counts.
        val years = 3L * 365 * 24 * 3600 * 1_000_000 * 3 / 128
        assertTrue(PcanTimestampTracker.ticksToMicros(years) > 0)
    }

    @Test
    fun firstTimestampIsZeroAndIncreases() {
        val t = PcanTimestampTracker()
        assertEquals(0, t.toMicros(0x1000, 0))
        assertEquals(PcanTimestampTracker.ticksToMicros(100), t.toMicros(0x1064, (100 * tickNanos).toLong()))
    }

    @Test
    fun wrapsAt16Bits() {
        val t = PcanTimestampTracker()
        t.toMicros(0xFFF0, 0)
        val us = t.toMicros(0x0010, (0x20 * tickNanos).toLong())
        assertEquals(PcanTimestampTracker.ticksToMicros(0x20), us)
    }

    @Test
    fun hostClockResolvesWrapsAcrossLongGaps() {
        val t = PcanTimestampTracker()
        t.toMicros(0x0000, 0)
        // 10 s of silence is ~3.6 wraps; the same 16-bit value must map to ~10 s.
        val gapTicks = (10_000_000_000L / tickNanos).toLong()
        val us = t.toMicros((gapTicks and 0xFFFF).toInt(), 10_000_000_000L)
        assertEquals(PcanTimestampTracker.ticksToMicros(gapTicks), us)
    }

    @Test
    fun monotonicWithJitter() {
        val t = PcanTimestampTracker()
        var host = 0L
        var ticks = 0L
        var last = -1L
        repeat(10_000) {
            ticks += 250
            host = (ticks * tickNanos).toLong() + (it % 7) * 50_000
            val us = t.toMicros((ticks and 0xFFFF).toInt(), host)
            assertTrue(us > last)
            last = us
        }
    }
}
