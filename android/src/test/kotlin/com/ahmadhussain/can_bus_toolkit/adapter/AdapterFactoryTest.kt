package com.ahmadhussain.can_bus_toolkit.adapter

import com.ahmadhussain.can_bus_toolkit.adapter.gsusb.GsUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.pcan.PcanUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.pcan.PcanUsbCodec
import com.ahmadhussain.can_bus_toolkit.adapter.slcan.SlcanAdapter
import com.ahmadhussain.can_bus_toolkit.api.toMsg
import com.ahmadhussain.can_bus_toolkit.fakes.EventCollector
import com.ahmadhussain.can_bus_toolkit.fakes.FakeUsbIo
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo
import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class AdapterFactoryTest {
    @Test
    fun createsAdapterPerType() {
        val sink = EventCollector()
        assertIs<PcanUsbAdapter>(AdapterFactory.create(AdapterType.PCAN_USB, FakeUsbIo(), sink, "8.1"))
        assertIs<SlcanAdapter>(AdapterFactory.create(AdapterType.SLCAN, FakeUsbIo(), sink, null))
        assertIs<GsUsbAdapter>(AdapterFactory.create(AdapterType.GS_USB, FakeUsbIo(), sink, null))
    }

    @Test
    fun majorVersion() {
        assertEquals(8, AdapterFactory.majorVersion("8.1"))
        assertEquals(3, AdapterFactory.majorVersion(" 3 "))
        assertNull(AdapterFactory.majorVersion(null))
        assertNull(AdapterFactory.majorVersion("x.1"))
    }

    @Test
    fun capabilitiesMapToMessages() {
        val msg = Capabilities.forType(AdapterType.PCAN_USB).toMsg()
        assertTrue(msg.listenOnly && msg.errorCounters && msg.hardwareTimestamps && msg.busState)
        assertEquals(9, msg.bitrates.size)
        assertEquals(500000L, msg.bitrates[6])
        assertTrue(Capabilities.forType(AdapterType.GS_USB).toMsg().isExperimental)
    }

    @Test
    fun pcanCommandWithoutArguments() {
        val cmd = PcanUsbCodec.command(0x04, 0x01)
        assertEquals(16, cmd.size)
        assertEquals(0x04, cmd[0].toInt())
    }

    /** Minimal adapter exercising BaseUsbAdapter's error paths. */
    private class ThrowingAdapter(io: UsbIo, sink: AdapterEventSink, val readThrows: Boolean) :
        BaseUsbAdapter(io, sink, MonotonicClock.SYSTEM) {
        override val type = AdapterType.SLCAN
        override val capabilities = Capabilities.forType(AdapterType.SLCAN)
        override val rxBufferSize = 8
        var reads = 0
        override fun configure(config: NativeConfig) = Unit
        override fun transmit(frame: NativeFrame) = Unit
        override fun shutdown() = Unit
        override fun readOnce(buffer: ByteArray): Int {
            reads++
            if (readThrows) throw IllegalStateException("read")
            return if (reads == 1) 1 else { Thread.sleep(20); -1 }
        }
        override fun onData(buffer: ByteArray, length: Int) = throw IllegalStateException("decode")
    }

    @Test
    fun baseAdapter_decodeFailureIsNonFatal() = runBlocking {
        val sink = EventCollector()
        val a = ThrowingAdapter(FakeUsbIo(), sink, readThrows = false)
        a.open(NativeConfig(500000))
        sink.awaitCount { sink.errors.isNotEmpty() }
        assertTrue(!sink.errors.first().fatal)
        a.close()
    }

    @Test
    fun baseAdapter_throwingReadsCountAsFailures() = runBlocking {
        val sink = EventCollector()
        val a = ThrowingAdapter(FakeUsbIo(), sink, readThrows = true)
        a.open(NativeConfig(500000))
        sink.awaitCount { sink.errors.any { it.fatal } }
        a.close()
    }
}
