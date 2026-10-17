package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertSame
import kotlin.test.assertTrue

internal class BusLoadEstimatorTest {
    @Test
    fun sharedVectorsWithDart() {
        // Same table as test/core/bus_load_test.dart.
        val vectors = listOf(Triple(false, 0, 55), Triple(false, 1, 65), Triple(false, 8, 135), Triple(true, 0, 80), Triple(true, 8, 160))
        for ((ext, n, bits) in vectors) assertEquals(bits, BusLoadEstimator.bitsFor(ext, n), "$ext/$n")
    }

    @Test
    fun frameBitsAndPercent() {
        assertEquals(55, BusLoadEstimator.frameBits(NativeFrame(1, ByteArray(0), dlc = 8, isRtr = true)))
        assertEquals(55, BusLoadEstimator.frameBits(NativeFrame(4, ByteArray(8), isError = true)))
        assertEquals(160, BusLoadEstimator.frameBits(NativeFrame(1, ByteArray(8), isExtended = true)))
        assertEquals(50.0, BusLoadEstimator.percent(250_000, 500_000, 1_000_000_000))
        assertEquals(100.0, BusLoadEstimator.percent(2_000_000, 500_000, 1_000_000_000))
        assertEquals(0.0, BusLoadEstimator.percent(1, 500_000, 0))
        assertEquals(0.0, BusLoadEstimator.percent(1, 0, 1))
    }
}

internal class FilterSetTest {
    private fun rx(id: Int, ext: Boolean = false) = NativeFrame(id, ByteArray(0), isExtended = ext)

    @Test
    fun matchingRules() {
        val set = FilterSet.of(listOf(NativeFilter(0x7E8, 0x7F8, false), NativeFilter(0x18DAF100, 0x1FFFFF00, true)))
        assertFalse(set.isEmpty)
        assertTrue(set.accepts(rx(0x7EF)))
        assertFalse(set.accepts(rx(0x7F0)))
        assertFalse(set.accepts(rx(0x7E8, ext = true)))
        assertTrue(set.accepts(rx(0x18DAF110, ext = true)))
        assertTrue(set.accepts(rx(0x100).copy(isTx = true)))
        assertTrue(set.accepts(NativeFrame(4, ByteArray(0), isError = true)))
    }

    @Test
    fun emptyAcceptsAllAndValidation() {
        assertSame(FilterSet.ACCEPT_ALL, FilterSet.of(emptyList()))
        assertTrue(FilterSet.ACCEPT_ALL.isEmpty)
        assertTrue(FilterSet.ACCEPT_ALL.accepts(rx(1)))
        for (bad in listOf(NativeFilter(0x800, 0x7FF, false), NativeFilter(0, 0x800, false), NativeFilter(-1, 0, true))) {
            assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { FilterSet.of(listOf(bad)) }.code)
        }
    }
}

internal class PackedFramesTest {
    @Test
    fun roundTripAllKinds() {
        val frames = listOf(
            NativeFrame(0x7FF, ByteArray(8) { (it * 17).toByte() }, timestampMicros = 1L shl 40),
            NativeFrame(0x1FFFFFFF, byteArrayOf(1, 2), isExtended = true, isTx = true, timestampMicros = 5),
            NativeFrame(0x123, ByteArray(0), dlc = 8, isRtr = true),
            NativeFrame(0x204, ByteArray(8), isError = true, timestampMicros = -1),
        )
        val buf = ByteArray(frames.size * PackedFrames.RECORD_SIZE)
        frames.forEachIndexed { i, f -> PackedFrames.write(f, buf, i * PackedFrames.RECORD_SIZE) }
        frames.forEachIndexed { i, f -> assertEquals(f, PackedFrames.read(buf, i * PackedFrames.RECORD_SIZE)) }
    }

    @Test
    fun layoutIsLittleEndian() {
        val buf = ByteArray(24)
        PackedFrames.write(NativeFrame(0x12345678 and 0x1FFFFFFF, byteArrayOf(0xAA.toByte()), isExtended = true, timestampMicros = 0x0102), buf, 0)
        assertEquals(listOf(0x78, 0x56, 0x34, 0x12), (0..3).map { buf[it].toInt() and 0xFF })
        assertEquals(PackedFrames.FLAG_EXTENDED, buf[4].toInt())
        assertEquals(1, buf[5].toInt())
        assertEquals(listOf(0x02, 0x01), (8..9).map { buf[it].toInt() })
        assertEquals(0xAA, buf[16].toInt() and 0xFF)
        assertEquals(0, buf[17].toInt())
    }
}
