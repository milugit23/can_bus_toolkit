package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.adapter.gsusb.BitTimingCalculator
import com.ahmadhussain.can_bus_toolkit.adapter.gsusb.CANDLELIGHT_TIMING
import com.ahmadhussain.can_bus_toolkit.adapter.gsusb.GsUsbCodec
import com.ahmadhussain.can_bus_toolkit.adapter.gsusb.btConstBytes
import com.ahmadhussain.can_bus_toolkit.fakes.FakeConnector
import com.ahmadhussain.can_bus_toolkit.logging.CandumpFileWriter
import com.ahmadhussain.can_bus_toolkit.logging.FrameLogger
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.model.UsbDeviceInfo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import java.io.IOException
import java.io.Writer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotSame
import kotlin.test.assertSame
import kotlin.test.assertTrue

/** Regressions for the phase 11 review findings. */
@OptIn(ExperimentalCoroutinesApi::class)
internal class ReviewRegressionTest {
    private val connector = FakeConnector()
    private val listener = RecordingListener()

    private fun device(name: String = "/dev/bus/usb/001/002") =
        UsbDeviceInfo(name, 0x0C72, 0x000C, null, null, "S1", AdapterType.PCAN_USB, "PEAK PCAN-USB", true)

    @Test
    fun periodicCannotStartAfterStopAll() = runTest {
        val p = PeriodicSender(backgroundScope, { 0 }) { }
        p.stopAll()
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { p.start(NativeFrame(1, ByteArray(0)), 1000) }.code)
    }

    @Test
    fun closingSessionRejectsNewOwners() = runTest {
        val r = BusRegistry(backgroundScope, StandardTestDispatcher(testScheduler), connector, listener)
        val engine = SessionOwner.Engine()
        val s = r.open(device(), NativeConfig(500000), false, engine)
        assertTrue(s.hasEngineOwner())
        assertTrue(s.tryRetain(SessionOwner.Logging))
        s.release(engine)
        s.release(SessionOwner.Logging)
        assertFalse(s.tryRetain(engine))
        assertTrue(s.isClosed)
    }

    @Test
    fun enginesOwnTheirOwnBuses() = runTest {
        val r = BusRegistry(backgroundScope, StandardTestDispatcher(testScheduler), connector, listener)
        val ui = SessionOwner.Engine()
        val headless = SessionOwner.Engine()
        val s = r.open(device(), NativeConfig(500000), false, ui)
        assertEquals(ErrorCode.ALREADY_OPEN, assertFailsWith<ToolkitException> {
            r.open(device(), NativeConfig(500000), false, headless)
        }.code)
        // The headless engine detaching does not touch the UI engine's bus.
        r.releaseAll(headless)
        assertFalse(s.isClosed)
        r.releaseAll(ui)
        assertTrue(s.isClosed)
    }

    @Test
    fun waitingSessionBlocksOpeningTheReplugggedAdapter() = runTest {
        val r = BusRegistry(backgroundScope, StandardTestDispatcher(testScheduler), connector, listener)
        val engine = SessionOwner.Engine()
        val s = r.open(device(), NativeConfig(500000), true, engine)
        s.onDeviceDetached(s.deviceName)
        advanceTimeBy(10)
        runCurrent()
        assertTrue(s.isWaitingForDevice)
        assertEquals(ErrorCode.ALREADY_OPEN, assertFailsWith<ToolkitException> {
            r.open(device("/dev/bus/usb/001/009"), NativeConfig(500000), false, SessionOwner.Engine())
        }.code)
        val shared = r.open(device("/dev/bus/usb/001/009"), NativeConfig(500000), false, SessionOwner.Logging)
        assertSame(s, shared)
        s.close()
    }

    @Test
    fun replacesASessionThatIsClosing() = runTest {
        val r = BusRegistry(backgroundScope, StandardTestDispatcher(testScheduler), connector, listener)
        val first = r.open(device(), NativeConfig(500000), false, SessionOwner.Logging)
        // Simulate the window between the last release and close(): mark closing by releasing.
        first.release(SessionOwner.Logging)
        val second = r.open(device(), NativeConfig(500000), false, SessionOwner.Engine())
        assertNotSame(first, second)
        assertTrue(first.isClosed)
        assertEquals(BusState.ACTIVE, second.currentState.state.let { runCurrent(); second.currentState.state })
        second.close()
    }

    @Test
    fun hostileBtConstIsRejectedAndSearchIsBounded() {
        assertFailsWith<IllegalArgumentException> {
            GsUsbCodec.parseBtConst(btConstBytes(0, CANDLELIGHT_TIMING.copy(brpMax = Int.MAX_VALUE)))
        }
        assertFailsWith<IllegalArgumentException> {
            GsUsbCodec.parseBtConst(btConstBytes(0, CANDLELIGHT_TIMING.copy(fclk = 0)))
        }
        val start = System.nanoTime()
        BitTimingCalculator.calculate(500000, CANDLELIGHT_TIMING.copy(brpMax = Int.MAX_VALUE))
        assertTrue((System.nanoTime() - start) < 1_000_000_000, "bit timing search must be capped")
    }

    @Test
    fun loggerWriteFailureStopsCleanly() = runBlocking {
        val failing = object : Writer() {
            override fun write(cbuf: CharArray, off: Int, len: Int) = throw IOException("No space left on device")
            override fun flush() = Unit
            override fun close() = Unit
        }
        var reported: Throwable? = null
        val logger = FrameLogger(CandumpFileWriter(failing, 0), FilterSet.ACCEPT_ALL, CoroutineScope(Dispatchers.IO)) { reported = it }
        logger.offer(NativeFrame(1, ByteArray(0)))
        logger.close()
        assertIs<IOException>(reported)
        assertIs<IOException>(logger.failure)
        logger.offer(NativeFrame(2, ByteArray(0))) // ignored, no exception
        assertEquals(0, logger.framesWritten)
    }

    @Test
    fun loggerKeepsEveryFrameAcrossFlushes() = runBlocking {
        val out = java.io.StringWriter()
        val logger = FrameLogger(CandumpFileWriter(out, 0), FilterSet.ACCEPT_ALL, CoroutineScope(Dispatchers.IO), capacity = 100_000)
        repeat(20_000) { logger.offer(NativeFrame(it and 0x7FF, ByteArray(0))) }
        logger.close()
        assertEquals(20_000, logger.framesWritten + logger.framesDropped)
        assertEquals(logger.framesWritten.toInt(), out.toString().lines().count { it.isNotEmpty() })
    }
}
