package com.ahmadhussain.can_bus_toolkit.adapter.slcan

import com.ahmadhussain.can_bus_toolkit.fakes.EventCollector
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.bulk
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.iface
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.interrupt
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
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

internal class SlcanAdapterTest {
    private val io = FakeUsbIo(
        listOf(iface(0, 0x02, 0x02, interrupt(0x83)), iface(1, 0x0A, 0, bulk(0x81), bulk(0x01))),
    )
    private val events = EventCollector()
    private val sent = java.util.concurrent.CopyOnWriteArrayList<String>()

    /** Scripted device: answers each command line via [reply]. */
    @Volatile
    private var reply: (String) -> String? = { cmd -> if (cmd.startsWith("F")) "\u0007" else "\r" }

    private var adapter = SlcanAdapter(io, events, responseTimeoutMs = 150, statusPollMs = 0)

    init {
        io.onWrite = { ep, bytes ->
            if (ep == 0x01) {
                val cmd = String(bytes, Charsets.US_ASCII)
                sent += cmd
                reply(cmd)?.let { io.enqueueIn(0x81, it.toByteArray(Charsets.US_ASCII)) }
            }
        }
    }

    @AfterTest
    fun tearDown() = runBlocking { adapter.close() }

    @Test
    fun open_sendsCloseBitrateOpen() = runBlocking {
        adapter.open(NativeConfig(500000))
        assertEquals(listOf("C\r", "S6\r", "O\r"), sent)
        val coding = io.controlRequests().single()
        assertEquals(0x20, coding.request)
        events.awaitCount { events.states.isNotEmpty() }
        assertEquals(BusState.ACTIVE, events.states.first().state)
    }

    @Test
    fun open_listenOnlyUsesL() = runBlocking {
        adapter.open(NativeConfig(125000, listenOnly = true))
        assertEquals(listOf("C\r", "S4\r", "L\r"), sent)
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { adapter.send(NativeFrame(1, ByteArray(0))) }.code)
    }

    @Test
    fun open_bellRejectsBitrate() = runBlocking {
        reply = { cmd -> if (cmd.startsWith("S")) "\u0007" else "\r" }
        val e = assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000)) }
        assertEquals(ErrorCode.CONFIG, e.code)
        assertTrue(io.isClosed)
    }

    @Test
    fun open_silentFirmwareIsAccepted() = runBlocking {
        reply = { null }
        adapter.open(NativeConfig(1000000))
        assertEquals(listOf("C\r", "S8\r", "O\r"), sent)
    }

    @Test
    fun open_rejectsLoopbackAndUnknownBitrate() = runBlocking {
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000, loopback = true)) }.code)
        val other = SlcanAdapter(FakeUsbIo(io.interfaces), events, responseTimeoutMs = 50, statusPollMs = 0)
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { other.open(NativeConfig(95000)) }.code)
    }

    @Test
    fun open_withoutCdcInterface() = runBlocking {
        val bare = SlcanAdapter(FakeUsbIo(emptyList()), events, responseTimeoutMs = 50, statusPollMs = 0)
        assertEquals(ErrorCode.UNSUPPORTED, assertFailsWith<ToolkitException> { bare.open(NativeConfig(500000)) }.code)
    }

    @Test
    fun receive_framesSplitAcrossReads() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.enqueueIn(0x81, "t7E8303".toByteArray(), "410C\rT18DAF".toByteArray(), "1101AA\rz\r".toByteArray())
        val frames = events.awaitFrames(2)
        assertEquals(0x7E8, frames[0].id)
        assertContentEquals(byteArrayOf(0x03, 0x41, 0x0C), frames[0].data)
        assertEquals(0x18DAF110, frames[1].id)
        assertTrue(frames.none { it.isTx })
    }

    @Test
    fun receive_unsolicitedBellAndMalformedAreNonFatal() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.enqueueIn(0x81, "\u0007t12Z1\r".toByteArray())
        events.awaitCount { events.errors.size >= 2 }
        assertTrue(events.errors.none { it.fatal })
    }

    @Test
    fun send_writesFrameAndReportsTx() = runBlocking {
        adapter.open(NativeConfig(500000))
        adapter.send(NativeFrame(0x7DF, byteArrayOf(0x02, 0x01, 0x0C)))
        adapter.send(NativeFrame(0x123, ByteArray(0), dlc = 4, isRtr = true))
        assertEquals(listOf("t7DF302010C\r", "r1234\r"), sent.drop(3))
        assertEquals(listOf(0x7DF, 0x123), events.frames.filter { it.isTx }.map { it.id })
    }

    @Test
    fun statusPolling_updatesStateWhenSupported() = runBlocking {
        reply = { cmd -> if (cmd == "F\r") "F20\r" else "\r" }
        adapter = SlcanAdapter(io, events, responseTimeoutMs = 150, statusPollMs = 20)
        adapter.open(NativeConfig(500000))
        events.awaitCount { events.states.any { it.state == BusState.ERROR_PASSIVE } }
        reply = { cmd -> if (cmd == "F\r") "F04\r" else "\r" }
        events.awaitCount { events.states.any { it.state == BusState.ERROR_WARNING } }
        reply = { cmd -> if (cmd == "F\r") "F00\r" else "\r" }
        events.awaitCount { events.states.last().state == BusState.ACTIVE && events.states.size >= 4 }
    }

    @Test
    fun statusPolling_stopsWhenUnsupported() = runBlocking {
        adapter = SlcanAdapter(io, events, responseTimeoutMs = 100, statusPollMs = 10)
        adapter.open(NativeConfig(500000))
        Thread.sleep(300)
        assertEquals(1, sent.count { it == "F\r" })
    }

    @Test
    fun close_sendsCloseAndReleases() = runBlocking {
        adapter.open(NativeConfig(500000))
        adapter.close()
        adapter.close()
        assertEquals("C\r", sent.last())
        assertEquals(1, io.closeCount)
    }

    @Test
    fun detachedDeviceIsReportedAsFatal() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.failInImmediately = true
        events.awaitCount { events.errors.any { it.fatal } }
    }
}
