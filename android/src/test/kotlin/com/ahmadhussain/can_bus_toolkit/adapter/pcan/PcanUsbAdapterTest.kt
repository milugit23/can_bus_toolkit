package com.ahmadhussain.can_bus_toolkit.adapter.pcan

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.MonotonicClock
import com.ahmadhussain.can_bus_toolkit.fakes.EventCollector
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.bulk
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.iface
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.CanErrors
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ErrorCounters
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlinx.coroutines.runBlocking
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

internal class PcanUsbAdapterTest {
    private val pcanInterfaces = listOf(iface(0, 0xFF, 0, bulk(0x01), bulk(0x81), bulk(0x02), bulk(0x82)))
    private val io = FakeUsbIo(pcanInterfaces)
    private val events = EventCollector()
    private val sleeps = mutableListOf<Long>()
    private var adapter = adapter(revision = 8)

    private fun adapter(revision: Int?) = PcanUsbAdapter(io, events, deviceRevision = revision, sleep = { sleeps += it })

    @AfterTest
    fun tearDown() = runBlocking { adapter.close() }

    private fun commands() = io.writes(0x01).map { (it[0].toInt() and 0xFF) to (it[1].toInt() and 0xFF) to it[2].toInt() }

    @Test
    fun open_sendsReferenceSequenceWithSilentModeBeforeBusOn() = runBlocking {
        adapter.open(NativeConfig(500000))
        assertEquals(
            listOf(
                (0x01 to 0x02) to 0x3A, // bitrate, BTR1
                (0x0A to 0x02) to 0,    // ext VCC off
                (0x0B to 0x02) to 0x06, // error counter reporting
                (0x03 to 0x03) to 0,    // silent mode off
                (0x03 to 0x02) to 1,    // bus on
            ),
            commands(),
        )
        assertEquals(listOf(10L, 10L), sleeps)
        assertEquals(listOf(0), io.claimed)
        events.awaitCount { events.states.isNotEmpty() }
        assertEquals(AdapterEvent.State(BusState.ACTIVE, ErrorCounters(0, 0)), events.states.first())
    }

    @Test
    fun open_listenOnlyEnablesSilentMode() = runBlocking {
        adapter.open(NativeConfig(250000, listenOnly = true))
        assertTrue((0x03 to 0x03) to 1 in commands())
        assertEquals(0x01, io.writes(0x01).first()[3].toInt()) // BTR0 for 250k
    }

    @Test
    fun open_oldFirmwareRejectsListenOnlyAndSkipsSilentCommand() = runBlocking {
        adapter = adapter(revision = 3)
        val e = assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000, listenOnly = true)) }
        assertEquals(ErrorCode.CONFIG, e.code)
        assertTrue(io.isClosed)

        val io2 = FakeUsbIo(pcanInterfaces)
        val old = PcanUsbAdapter(io2, events, deviceRevision = 3, sleep = {})
        old.open(NativeConfig(500000))
        assertTrue(io2.writes(0x01).none { it[0].toInt() == 0x03 && it[1].toInt() == 0x03 })
        old.close()
    }

    @Test
    fun open_unknownRevisionStillSendsSilentMode() = runBlocking {
        adapter = adapter(revision = null)
        adapter.open(NativeConfig(500000, listenOnly = true))
        assertTrue((0x03 to 0x03) to 1 in commands())
    }

    @Test
    fun open_rejectsUnsupportedConfig() = runBlocking {
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000, loopback = true)) }.code)
        val a2 = PcanUsbAdapter(FakeUsbIo(pcanInterfaces), events, 8, sleep = {})
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { a2.open(NativeConfig(33333)) }.code)
    }

    @Test
    fun open_missingEndpointsOrClaimFailure() = runBlocking {
        val noEp = PcanUsbAdapter(FakeUsbIo(listOf(iface(0, 0xFF, 0, bulk(0x82)))), events, 8, sleep = {})
        assertEquals(ErrorCode.UNSUPPORTED, assertFailsWith<ToolkitException> { noEp.open(NativeConfig(500000)) }.code)
        val none = PcanUsbAdapter(FakeUsbIo(emptyList()), events, 8, sleep = {})
        assertEquals(ErrorCode.UNSUPPORTED, assertFailsWith<ToolkitException> { none.open(NativeConfig(500000)) }.code)
        val claimIo = FakeUsbIo(pcanInterfaces).apply { claimResult = false }
        val claim = PcanUsbAdapter(claimIo, events, 8, sleep = {})
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { claim.open(NativeConfig(500000)) }.code)
        assertTrue(claimIo.isClosed)
    }

    @Test
    fun open_commandFailureIsIo() = runBlocking {
        io.writeLimit = -1
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000)) }.code)
    }

    @Test
    fun open_twiceOrAfterClose() = runBlocking {
        adapter.open(NativeConfig(500000))
        assertEquals(ErrorCode.ALREADY_OPEN, assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000)) }.code)
        adapter.close()
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000)) }.code)
    }

    @Test
    fun receive_framesWithHardwareTimestamps() = runBlocking {
        var now = 1_000_000_000L
        adapter = PcanUsbAdapter(io, events, 8, clock = MonotonicClock { now }, sleep = {})
        adapter.open(NativeConfig(500000))
        now += 5_000_000 // 5 ms after open
        io.enqueueIn(
            0x82,
            byteArrayOf(2, 2, 0x82.toByte(), 0x00, 0xFD.toByte(), 0x00, 0x10, 0x41, 0x0C, 0x02, 0x20, 0x00, 0x10, 0x55, 0x66),
        )
        val frames = events.awaitFrames(2)
        assertEquals(0x7E8, frames[0].id)
        assertContentEquals(byteArrayOf(0x41, 0x0C), frames[0].data)
        assertEquals(5000, frames[0].timestampMicros)
        // Second record: ts8 0x10 -> 0x1010 = 16 ticks after 0x1000 -> 682 us later.
        assertEquals(0x001, frames[1].id)
        assertEquals(5000 + PcanTimestampTracker.ticksToMicros(16), frames[1].timestampMicros)
    }

    @Test
    fun receive_statusRecordsDriveStateAndErrorFrames() = runBlocking {
        adapter.open(NativeConfig(500000))
        events.awaitCount { events.states.isNotEmpty() }
        // bus event rx=3 tx=130, then BUS_HEAVY -> passive (counter >= 128)
        io.enqueueIn(0x82, byteArrayOf(2, 2, 0x43, 0x05, 0x00, 0x00, 0x03, 0x82.toByte(), 0x40, 0x01, 0x08))
        events.awaitCount { events.states.any { it.state == BusState.ERROR_PASSIVE } }
        assertEquals(ErrorCounters(tx = 130, rx = 3), events.states.last().counters)
        val err = events.frames.single { it.isError }
        assertEquals(CanErrors.CRTL or CanErrors.CNT, err.id)
        assertEquals(CanErrors.CRTL_TX_PASSIVE, err.data[1].toInt())
        assertEquals(130, err.data[6].toInt() and 0xFF)

        // BUS_OFF, then RX overflow + recovery to active, QOVR ignored
        io.enqueueIn(0x82, byteArrayOf(2, 1, 0x40, 0x01, 0x10))
        events.awaitCount { events.states.any { it.state == BusState.BUS_OFF } }
        io.enqueueIn(0x82, byteArrayOf(2, 2, 0x40, 0x01, 0x02, 0x40, 0x01, 0x40))
        events.awaitCount { events.states.last().state == BusState.ACTIVE }
        assertTrue(events.frames.any { it.isError && it.id == CanErrors.CRTL && it.data[1].toInt() == CanErrors.CRTL_RX_OVERFLOW })
        assertTrue(events.frames.any { it.isError && it.id and CanErrors.BUSOFF != 0 })
    }

    @Test
    fun receive_heavyErrorsWithLowCountersIsWarning() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.enqueueIn(0x82, byteArrayOf(2, 1, 0x40, 0x01, 0x08))
        events.awaitCount { events.states.any { it.state == BusState.ERROR_WARNING } }
        // Same state again: no duplicate event; identical counters: no event.
        val before = events.states.size
        io.enqueueIn(0x82, byteArrayOf(2, 2, 0x40, 0x01, 0x08, 0x43, 0x05, 0x00, 0x00, 0x00, 0x00))
        io.enqueueIn(0x82, byteArrayOf(2, 1, 0x00, 0x20, 0x00, 0x00, 0x00))
        events.awaitFrames(2)
        assertEquals(before, events.states.size)
    }

    @Test
    fun receive_truncatedPacketReportsNonFatalError() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.enqueueIn(0x82, byteArrayOf(2, 2, 0x00, 0x20, 0x00, 0x00, 0x00, 0x00))
        events.awaitCount { events.errors.isNotEmpty() }
        assertTrue(!events.errors.single().fatal)
        assertEquals(1, events.frames.size)
    }

    @Test
    fun send_writesPacketWithIncrementingCounterAndReportsTx() = runBlocking {
        adapter.open(NativeConfig(500000))
        adapter.send(NativeFrame(0x123, byteArrayOf(1)))
        adapter.send(NativeFrame(0x124, byteArrayOf(2)))
        val tx = io.writes(0x02)
        assertEquals(listOf(0, 1), tx.map { it[63].toInt() })
        assertEquals(64, tx[0].size)
        val echoed = events.frames.filter { it.isTx }
        assertEquals(listOf(0x123, 0x124), echoed.map { it.id })
    }

    @Test
    fun send_failures() = runBlocking {
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { adapter.send(NativeFrame(1, ByteArray(0))) }.code)
        adapter.open(NativeConfig(500000))
        io.writeLimit = -1
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { adapter.send(NativeFrame(1, ByteArray(0))) }.code)
        adapter.close()
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { adapter.send(NativeFrame(1, ByteArray(0))) }.code)
    }

    @Test
    fun close_sendsBusOffAndIsIdempotent() = runBlocking {
        adapter.open(NativeConfig(500000))
        adapter.close()
        adapter.close()
        assertEquals((0x03 to 0x02) to 0, commands().last())
        assertEquals(1, io.closeCount)
    }

    @Test
    fun close_beforeOpenOnlyClosesConnection() = runBlocking {
        adapter.close()
        assertTrue(io.writes(0x01).isEmpty())
        assertTrue(io.isClosed)
    }

    @Test
    fun detachedDeviceIsReportedAsFatal() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.failInImmediately = true
        events.awaitCount { events.errors.any { it.fatal } }
        val e = events.errors.single { it.fatal }.error as ToolkitException
        assertEquals(ErrorCode.DISCONNECTED, e.code)
    }

    @Test
    fun receive_timeSyncBusLoadAndOtherRecordsAreConsumed() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.enqueueIn(
            0x82,
            byteArrayOf(2, 4, 0x42, 0x04, 0x00, 0x00, 0x10, 0x41, 0x03, 0x00, 0x05, 0x40, 0x09, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00),
        )
        val f = events.awaitFrames(1).single()
        assertEquals(0, f.id)
        assertTrue(events.errors.isEmpty())
    }
}
