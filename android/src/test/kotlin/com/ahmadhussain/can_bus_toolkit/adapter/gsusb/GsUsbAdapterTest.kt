package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

import com.ahmadhussain.can_bus_toolkit.fakes.EventCollector
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.bulk
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo.Companion.iface
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.CanErrors
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlinx.coroutines.runBlocking
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

internal class GsUsbAdapterTest {
    private val io = FakeUsbIo(listOf(iface(0, 0xFF, 0, bulk(0x81), bulk(0x02))))
    private val events = EventCollector()
    private var features = GsUsbCodec.FEATURE_LISTEN_ONLY or GsUsbCodec.FEATURE_LOOP_BACK or GsUsbCodec.FEATURE_HW_TIMESTAMP
    private var echo = true
    private var adapter = GsUsbAdapter(io, events, echoTimeoutMs = 100, sleep = { Thread.sleep(it) })

    init {
        io.controlHandler = { c, buf ->
            when {
                c.requestType == GsUsbCodec.REQUEST_IN && c.request == GsUsbCodec.BREQ_DEVICE_CONFIG ->
                    deviceConfigBytes().also { it.copyInto(buf!!) }.size
                c.requestType == GsUsbCodec.REQUEST_IN && c.request == GsUsbCodec.BREQ_BT_CONST ->
                    btConstBytes(features).also { it.copyInto(buf!!) }.size
                else -> c.data?.size ?: 0
            }
        }
        io.onWrite = { ep, bytes ->
            if (ep == 0x02 && echo) {
                val f = GsUsbCodec.decodeFrame(bytes, 0, withTimestamp = false)
                io.enqueueIn(0x81, hostFrame(f.echoId, f.canId, f.dlc, f.data, ts = 5000))
            }
        }
    }

    @AfterTest
    fun tearDown() = runBlocking { adapter.close() }

    private fun le32(b: ByteArray, at: Int) = ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).getInt(at)

    @Test
    fun open_sequenceAndFlags() = runBlocking {
        adapter.open(NativeConfig(500000, listenOnly = false, loopback = true))
        val reqs = io.controlRequests()
        assertEquals(
            listOf(
                GsUsbCodec.BREQ_HOST_FORMAT, GsUsbCodec.BREQ_DEVICE_CONFIG, GsUsbCodec.BREQ_BT_CONST,
                GsUsbCodec.BREQ_MODE, GsUsbCodec.BREQ_BITTIMING, GsUsbCodec.BREQ_MODE,
            ),
            reqs.map { it.request },
        )
        assertEquals(listOf(1, 1, 0, 0, 0, 0), reqs.map { it.value })
        assertTrue(reqs.all { it.index == 0 })
        assertContentEquals(GsUsbCodec.hostConfig(), reqs[0].data)
        assertEquals(GsUsbCodec.MODE_RESET, le32(reqs[3].data!!, 0))
        assertContentEquals(GsUsbCodec.bitTiming(BitTiming(6, 7, 2, 1, 6)), reqs[4].data)
        assertEquals(GsUsbCodec.MODE_START, le32(reqs[5].data!!, 0))
        assertEquals(GsUsbCodec.FEATURE_LOOP_BACK or GsUsbCodec.FEATURE_HW_TIMESTAMP, le32(reqs[5].data!!, 4))
        assertTrue(adapter.capabilities.loopback && adapter.capabilities.hardwareTimestamps)
        assertEquals(9, adapter.capabilities.bitrates.size)
    }

    @Test
    fun open_listenOnlyFlagAndTxRejected() = runBlocking {
        adapter.open(NativeConfig(250000, listenOnly = true))
        assertEquals(
            GsUsbCodec.FEATURE_LISTEN_ONLY or GsUsbCodec.FEATURE_HW_TIMESTAMP,
            le32(io.controlRequests().last().data!!, 4),
        )
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { adapter.send(NativeFrame(1, ByteArray(0))) }.code)
    }

    @Test
    fun open_capabilitiesNarrowedByDevice() = runBlocking {
        features = 0
        val e = assertFailsWith<ToolkitException> { adapter.open(NativeConfig(500000, listenOnly = true)) }
        assertEquals(ErrorCode.CONFIG, e.code)
        assertFalse(adapter.capabilities.listenOnly)
        assertFalse(adapter.capabilities.hardwareTimestamps)
        assertTrue(io.isClosed)
    }

    @Test
    fun open_failures() = runBlocking {
        val noEp = GsUsbAdapter(FakeUsbIo(listOf(iface(0, 0xFF, 0, bulk(0x82), bulk(0x01)))), events)
        assertEquals(ErrorCode.UNSUPPORTED, assertFailsWith<ToolkitException> { noEp.open(NativeConfig(500000)) }.code)

        val shortIo = FakeUsbIo(io.interfaces).apply { controlHandler = { c, _ -> if (c.requestType == GsUsbCodec.REQUEST_IN) 4 else 0 } }
        val short = GsUsbAdapter(shortIo, events)
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { short.open(NativeConfig(500000)) }.code)

        val failIo = FakeUsbIo(io.interfaces).apply { controlHandler = { _, _ -> -1 } }
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { GsUsbAdapter(failIo, events).open(NativeConfig(500000)) }.code)

        val claimIo = FakeUsbIo(io.interfaces).apply { claimResult = false }
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { GsUsbAdapter(claimIo, events).open(NativeConfig(500000)) }.code)

    }

    @Test
    fun open_noBitTimingForClock() = runBlocking {
        io.controlHandler = { c, buf ->
            when (c.request) {
                GsUsbCodec.BREQ_DEVICE_CONFIG -> deviceConfigBytes().also { it.copyInto(buf!!) }.size
                GsUsbCodec.BREQ_BT_CONST -> btConstBytes(0, CANDLELIGHT_TIMING.copy(fclk = 7_500_000)).also { it.copyInto(buf!!) }.size
                else -> c.data?.size ?: 0
            }
        }
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { adapter.open(NativeConfig(1000000)) }.code)
    }

    @Test
    fun receive_framesWithHardwareTimestampAndOverflow() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.enqueueIn(0x81, hostFrame(-1, 0x7E8, 2, byteArrayOf(1, 2), ts = 1000))
        val split = hostFrame(-1, 0x7E9, 1, byteArrayOf(3), flags = GsUsbCodec.FLAG_OVERFLOW, ts = 1500)
        io.enqueueIn(0x81, split.copyOfRange(0, 9), split.copyOfRange(9, 24))
        val frames = events.awaitFrames(3)
        assertEquals(0x7E8, frames[0].id)
        assertTrue(frames[1].isError && frames[1].data[1].toInt() == CanErrors.CRTL_RX_OVERFLOW)
        assertEquals(0x7E9, frames[2].id)
        assertEquals(500, frames[2].timestampMicros - frames[0].timestampMicros)
    }

    @Test
    fun receive_errorFramesUpdateState() = runBlocking {
        adapter.open(NativeConfig(500000))
        val data = byteArrayOf(0, CanErrors.CRTL_RX_PASSIVE.toByte(), 0, 0, 0, 0, 3, 140.toByte())
        io.enqueueIn(0x81, hostFrame(-1, 0x20000000 or CanErrors.CRTL or CanErrors.CNT, 8, data, ts = 1))
        events.awaitCount { events.states.any { it.state == BusState.ERROR_PASSIVE } }
        assertEquals(140, events.states.last().counters!!.rx)
        io.enqueueIn(0x81, hostFrame(-1, 0x20000000 or CanErrors.BUSOFF, 8, ByteArray(8), ts = 2))
        events.awaitCount { events.states.last().state == BusState.BUS_OFF }
    }

    @Test
    fun send_reportsTxOnEcho() = runBlocking {
        adapter.open(NativeConfig(500000))
        adapter.send(NativeFrame(0x123, byteArrayOf(9)))
        events.awaitCount { events.frames.any { it.isTx } }
        val tx = events.frames.single { it.isTx }
        assertEquals(0x123, tx.id)
        assertContentEquals(byteArrayOf(9), tx.data)
        // Unknown echo IDs are ignored.
        io.enqueueIn(0x81, hostFrame(7, 0x1, 0, ByteArray(0), ts = 1))
        Thread.sleep(150)
        assertEquals(1, events.frames.count { it.isTx })
    }

    @Test
    fun send_timesOutWhenNothingIsAcknowledged() = runBlocking {
        echo = false
        adapter.open(NativeConfig(500000))
        repeat(10) { adapter.send(NativeFrame(it, ByteArray(0))) }
        val e = assertFailsWith<ToolkitException> { adapter.send(NativeFrame(0x11, ByteArray(0))) }
        assertEquals(ErrorCode.TIMEOUT, e.code)
    }

    @Test
    fun send_writeFailureReleasesEchoSlot() = runBlocking {
        adapter.open(NativeConfig(500000))
        io.writeLimit = -1
        repeat(12) {
            assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { adapter.send(NativeFrame(1, ByteArray(0))) }.code)
        }
    }

    @Test
    fun withoutHardwareTimestampsUses20ByteFrames() = runBlocking {
        features = GsUsbCodec.FEATURE_LISTEN_ONLY
        echo = false
        adapter.open(NativeConfig(500000))
        io.enqueueIn(0x81, hostFrame(-1, 0x55, 0, ByteArray(0)) + hostFrame(-1, 0x56, 0, ByteArray(0)))
        assertEquals(listOf(0x55, 0x56), events.awaitFrames(2).map { it.id })
    }

    @Test
    fun close_resetsChannel() = runBlocking {
        adapter.open(NativeConfig(500000))
        adapter.close()
        adapter.close()
        val last = io.controlRequests().last()
        assertEquals(GsUsbCodec.BREQ_MODE, last.request)
        assertEquals(GsUsbCodec.MODE_RESET, le32(last.data!!, 0))
        assertEquals(1, io.closeCount)
    }
}
