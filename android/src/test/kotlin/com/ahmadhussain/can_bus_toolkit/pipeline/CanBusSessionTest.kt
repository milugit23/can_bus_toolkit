package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.fakes.FakeConnector
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

internal class RecordingListener : SessionListener {
    val batches = mutableListOf<FrameBatch>()
    val states = mutableListOf<BusStateEvent>()
    val stats = mutableListOf<BusStatistics>()
    override fun onFrames(batch: FrameBatch) { batches += batch }
    override fun onState(event: BusStateEvent) { states += event }
    override fun onStatistics(stats: BusStatistics) { this.stats += stats }

    val frames: List<NativeFrame>
        get() = batches.flatMap { b -> (0 until b.count).map { PackedFrames.read(b.packed, it * PackedFrames.RECORD_SIZE) } }
}

@OptIn(ExperimentalCoroutinesApi::class)
internal class CanBusSessionTest {
    private val dartOwner = SessionOwner.Engine()
    private val connector = FakeConnector()
    private val listener = RecordingListener()
    private val terminated = mutableListOf<CanBusSession>()

    private fun TestScope.session(
        config: NativeConfig = NativeConfig(500000),
        autoReconnect: Boolean = false,
        serial: String? = "S1",
    ) = CanBusSession(
        busId = 1, initialDeviceName = "/dev/bus/usb/001/002",
        identity = DeviceIdentity(0x0C72, 0x000C, serial), type = AdapterType.PCAN_USB,
        config = config, autoReconnect = autoReconnect, connector = connector, listener = listener,
        scope = backgroundScope, deliveryDispatcher = StandardTestDispatcher(testScheduler),
        nanoTime = { testScheduler.currentTime * 1_000_000 }, epochMicros = { 1_000_000 },
        onTerminated = { terminated += it },
    )

    private fun rx(id: Int, ts: Long = 0) = NativeFrame(id, byteArrayOf(id.toByte()), timestampMicros = ts)

    @Test
    fun start_opensAdapterAndReportsStates() = runTest {
        val s = session()
        s.start()
        runCurrent()
        assertEquals("/dev/bus/usb/001/002", connector.last.deviceName)
        assertEquals(NativeConfig(500000), connector.last.openConfig)
        assertEquals(listOf(BusState.CONNECTING, BusState.ACTIVE), listener.states.map { it.state })
        assertEquals(BusState.ACTIVE, s.currentState.state)
        assertEquals(1_000_000, s.startEpochMicros)
        s.close()
    }

    @Test
    fun start_failureTerminatesAndRethrows() = runTest {
        connector.openError = ToolkitException(ErrorCode.CONFIG, "bad")
        val s = session()
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { s.start() }.code)
        runCurrent()
        assertTrue(s.isClosed)
        assertTrue(connector.last.closed)
        assertEquals(BusState.DISCONNECTED, listener.states.last().state)
        assertEquals(listOf(s), terminated)
    }

    @Test
    fun frames_areBatchedAndFilteredButAlwaysCountedAndTapped() = runTest {
        val s = session()
        s.start()
        val tapped = mutableListOf<NativeFrame>()
        s.frameTap = { tapped += it }
        s.setFilters(listOf(NativeFilter(0x100, 0x7FF, false)))
        connector.last.receive(rx(0x100))
        connector.last.receive(rx(0x200))
        s.send(NativeFrame(0x300, ByteArray(0)))
        advanceTimeBy(20)
        runCurrent()
        assertEquals(listOf(0x100, 0x300), listener.frames.map { it.id })
        assertTrue(listener.frames.last().isTx)
        assertEquals(listOf(0x100, 0x200, 0x300), tapped.map { it.id })
        advanceTimeBy(1000)
        runCurrent()
        val stats = listener.stats.last()
        assertEquals(2, stats.rxFrames)
        assertEquals(1, stats.txFrames)
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { s.setFilters(listOf(NativeFilter(0x800, 0, false))) }.code)
        s.close()
    }

    @Test
    fun send_rules() = runTest {
        val listen = session(config = NativeConfig(500000, listenOnly = true))
        listen.start()
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { listen.send(rx(1)) }.code)
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { listen.startPeriodic(rx(1), 10_000) }.code)
        listen.close()
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { listen.send(rx(1)) }.code)
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { listen.startPeriodic(rx(1), 10_000) }.code)
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { listen.setFilters(emptyList()) }.code)

        val s = session()
        s.start()
        connector.last.sendError = ToolkitException(ErrorCode.IO, "tx")
        assertEquals(ErrorCode.IO, assertFailsWith<ToolkitException> { s.send(rx(1)) }.code)
        s.close()
    }

    @Test
    fun periodic_sendsUntilStoppedOrClosed() = runTest {
        val s = session()
        s.start()
        val id = s.startPeriodic(rx(0x55), 100_000)
        advanceTimeBy(350)
        runCurrent()
        assertEquals(3, connector.last.sent.size)
        s.stopPeriodic(id)
        val t2 = s.startPeriodic(rx(0x56), 100_000)
        assertTrue(t2 > id)
        s.close()
        advanceTimeBy(1000)
        assertEquals(3, connector.last.sent.count { it.id == 0x55 })
    }

    @Test
    fun detach_withoutReconnectDisconnectsCleanly() = runTest {
        val s = session()
        s.start()
        s.startPeriodic(rx(1), 10_000)
        s.onDeviceDetached("/dev/bus/usb/009/009") // other device: ignored
        runCurrent()
        assertFalse(s.isClosed)
        s.onDeviceDetached("/dev/bus/usb/001/002")
        advanceTimeBy(50)
        runCurrent()
        assertTrue(s.isClosed)
        assertTrue(connector.last.closed)
        assertEquals(BusStateEvent(1, BusState.DISCONNECTED, null, "device detached"), listener.states.last())
        assertEquals(listOf(s), terminated)
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { s.send(rx(1)) }.code)
        s.close() // idempotent
        assertEquals(1, terminated.size)
    }

    @Test
    fun fatalAdapterError_isTreatedAsDetach() = runTest {
        val s = session()
        s.start()
        connector.last.failFatally()
        advanceTimeBy(50)
        runCurrent()
        assertTrue(s.isClosed)
        assertEquals("USB reads keep failing", listener.states.last().reason)
    }

    @Test
    fun autoReconnect_fullCycle() = runTest {
        val s = session(autoReconnect = true)
        s.start()
        s.startPeriodic(rx(0x77), 100_000)
        advanceTimeBy(150)
        val first = connector.last
        assertEquals(1, first.sent.size)

        s.onDeviceDetached("/dev/bus/usb/001/002")
        runCurrent()
        assertFalse(s.isClosed)
        assertTrue(first.closed)
        assertEquals(BusState.CONNECTING, s.currentState.state)
        assertTrue(s.currentState.reason!!.contains("waiting"))
        assertEquals(ErrorCode.DISCONNECTED, assertFailsWith<ToolkitException> { s.send(rx(1)) }.code)
        advanceTimeBy(500)
        assertEquals(1, first.sent.size) // periodic paused

        // Wrong adapter, then ours without permission, then with permission.
        s.onDeviceAvailable("/dev/bus/usb/001/005", 0x1D50, 0x606F, null, true)
        s.onDeviceAvailable("/dev/bus/usb/001/006", 0x0C72, 0x000C, "OTHER", true)
        runCurrent()
        assertEquals(1, connector.created.size)
        s.onDeviceAvailable("/dev/bus/usb/001/007", 0x0C72, 0x000C, null, false)
        runCurrent()
        assertEquals("device re-attached; USB permission required", s.currentState.reason)
        s.onDeviceAvailable("/dev/bus/usb/001/007", 0x0C72, 0x000C, "S1", true)
        runCurrent()
        val second = connector.last
        assertEquals(2, connector.created.size)
        assertEquals("/dev/bus/usb/001/007", second.deviceName)
        assertEquals("/dev/bus/usb/001/007", s.deviceName)
        assertEquals(BusState.ACTIVE, s.currentState.state)

        advanceTimeBy(150)
        assertEquals(1, second.sent.size) // periodic resumed with same frame
        assertEquals(0x77, second.sent.single().id)

        // Timestamps continue from session start across the reconnect.
        second.receive(rx(0x10, ts = 0))
        advanceTimeBy(20)
        runCurrent()
        assertTrue(listener.frames.last { it.id == 0x10 }.timestampMicros >= 650_000)

        // Events from the first adapter are ignored now.
        first.receive(rx(0x99))
        first.failFatally()
        advanceTimeBy(20)
        runCurrent()
        assertFalse(listener.frames.any { it.id == 0x99 })
        assertFalse(s.isClosed)
        s.close()
        runCurrent()
        assertEquals(BusState.DISCONNECTED, listener.states.last().state)
    }

    @Test
    fun autoReconnect_failedReopenKeepsWaiting() = runTest {
        val s = session(autoReconnect = true, serial = null)
        s.start()
        s.onDeviceDetached(s.deviceName)
        runCurrent()
        connector.openError = ToolkitException(ErrorCode.IO, "busy")
        s.onDeviceAvailable("/dev/x", 0x0C72, 0x000C, "ANY", true)
        runCurrent()
        assertEquals("reconnect failed: busy", s.currentState.reason)
        assertFalse(s.isClosed)
        connector.openError = null
        s.onDeviceAvailable("/dev/y", 0x0C72, 0x000C, "ANY", true)
        runCurrent()
        assertEquals(BusState.ACTIVE, s.currentState.state)
        s.close()
    }

    @Test
    fun availableEventsAreIgnoredUnlessWaiting() = runTest {
        val s = session(autoReconnect = true)
        s.start()
        s.onDeviceAvailable("/dev/z", 0x0C72, 0x000C, "S1", true)
        runCurrent()
        assertEquals(1, connector.created.size)
        s.close()
        s.onDeviceAvailable("/dev/z", 0x0C72, 0x000C, "S1", true)
        s.onDeviceDetached("/dev/bus/usb/001/002")
        runCurrent()
        assertEquals(1, connector.created.size)
    }

    @Test
    fun owners_closeWhenLastIsReleased() = runTest {
        val s = session()
        s.start()
        s.retain(dartOwner)
        s.retain(SessionOwner.Logging)
        assertTrue(s.hasOwner(dartOwner))
        s.release(dartOwner)
        assertFalse(s.isClosed)
        assertFalse(s.hasOwner(dartOwner))
        s.release(SessionOwner.Logging)
        assertTrue(s.isClosed)
    }

    @Test
    fun identityMatching() {
        val withSerial = DeviceIdentity(1, 2, "A")
        assertTrue(withSerial.matches(1, 2, "A"))
        assertTrue(withSerial.matches(1, 2, null))
        assertFalse(withSerial.matches(1, 2, "B"))
        assertFalse(withSerial.matches(1, 3, "A"))
        assertTrue(DeviceIdentity(1, 2, null).matches(1, 2, "X"))
    }

    @Test
    fun adapterStateChangesAreForwardedOnce() = runTest {
        val s = session()
        s.start()
        val sink = connector.last.sink
        sink.onEvent(com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent.State(BusState.ERROR_PASSIVE, com.ahmadhussain.can_bus_toolkit.model.ErrorCounters(130, 0)))
        sink.onEvent(com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent.State(BusState.ERROR_PASSIVE, com.ahmadhussain.can_bus_toolkit.model.ErrorCounters(130, 0)))
        sink.onEvent(com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent.Error(RuntimeException("x"), fatal = false))
        runCurrent()
        assertEquals(1, listener.states.count { it.state == BusState.ERROR_PASSIVE })
        assertNotNull(listener.states.last().counters)
        assertFalse(s.isClosed)
        s.close()
    }
}
