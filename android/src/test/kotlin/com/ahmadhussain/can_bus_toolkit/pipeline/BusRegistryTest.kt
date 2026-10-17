package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.fakes.FakeConnector
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.DeviceEvent
import com.ahmadhussain.can_bus_toolkit.model.DeviceEventType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.model.UsbDeviceInfo
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
internal class BusRegistryTest {
    private val connector = FakeConnector()
    private val listener = RecordingListener()

    private fun device(name: String = "/dev/bus/usb/001/002", type: AdapterType = AdapterType.PCAN_USB, permission: Boolean = true) =
        UsbDeviceInfo(name, 0x0C72, 0x000C, null, null, "S1", type, "PEAK PCAN-USB", permission)

    private fun TestScope.registry() = BusRegistry(backgroundScope, StandardTestDispatcher(testScheduler), connector, listener)

    @Test
    fun open_requiresPermissionAndChecksCapabilities() = runTest {
        val r = registry()
        assertEquals(ErrorCode.PERMISSION_DENIED, assertFailsWith<ToolkitException> {
            r.open(device(permission = false), NativeConfig(500000), false, SessionOwner.DART)
        }.code)
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> {
            r.open(device(type = AdapterType.SLCAN), NativeConfig(500000, loopback = true), false, SessionOwner.DART)
        }.code)
        assertTrue(connector.created.isEmpty())
    }

    @Test
    fun open_secondDartOpenFailsLoggingAttaches() = runTest {
        val r = registry()
        val s = r.open(device(), NativeConfig(500000), false, SessionOwner.DART)
        assertSame(s, r.get(s.busId))
        assertSame(s, r.findByDevice("/dev/bus/usb/001/002"))
        assertEquals(ErrorCode.ALREADY_OPEN, assertFailsWith<ToolkitException> {
            r.open(device(), NativeConfig(500000), false, SessionOwner.DART)
        }.code)
        assertEquals(ErrorCode.ALREADY_OPEN, assertFailsWith<ToolkitException> {
            r.open(device(), NativeConfig(250000), false, SessionOwner.LOGGING)
        }.code)
        val shared = r.open(device(), NativeConfig(500000), false, SessionOwner.LOGGING)
        assertSame(s, shared)
        assertEquals(1, connector.created.size)
        r.releaseAll(SessionOwner.DART)
        assertTrue(!s.isClosed)
        r.releaseAll(SessionOwner.LOGGING)
        assertTrue(s.isClosed)
        assertEquals(ErrorCode.CLOSED, assertFailsWith<ToolkitException> { r.get(s.busId) }.code)
        assertTrue(r.all().isEmpty())
    }

    @Test
    fun open_failureIsNotRegistered() = runTest {
        val r = registry()
        connector.openError = ToolkitException(ErrorCode.IO, "x")
        assertFailsWith<ToolkitException> { r.open(device(), NativeConfig(500000), false, SessionOwner.DART) }
        assertTrue(r.all().isEmpty())
        connector.openError = null
        val s = r.open(device(), NativeConfig(500000), false, SessionOwner.DART)
        assertEquals(2, s.busId)
        s.close()
    }

    @Test
    fun deviceEventsAreRoutedAndTerminationIsReported() = runTest {
        val r = registry()
        val ended = mutableListOf<Long>()
        r.addTerminationListener { ended += it.busId }
        val plain = r.open(device(), NativeConfig(500000), false, SessionOwner.DART)
        val auto = r.open(device("/dev/bus/usb/001/003"), NativeConfig(500000), true, SessionOwner.DART)
        r.onDeviceEvent(DeviceEvent(DeviceEventType.PERMISSION_DENIED, device()))
        r.onDeviceEvent(DeviceEvent(DeviceEventType.DETACHED, device()))
        r.onDeviceEvent(DeviceEvent(DeviceEventType.DETACHED, device("/dev/bus/usb/001/003")))
        advanceTimeBy(50)
        runCurrent()
        assertTrue(plain.isClosed)
        assertEquals(listOf(plain.busId), ended)
        assertNull(r.findByDevice("/dev/bus/usb/001/002"))
        assertEquals(BusState.CONNECTING, auto.currentState.state)
        r.onDeviceEvent(DeviceEvent(DeviceEventType.ATTACHED, device("/dev/bus/usb/001/009")))
        runCurrent()
        assertEquals(BusState.ACTIVE, auto.currentState.state)
        assertEquals("/dev/bus/usb/001/009", auto.deviceName)
        r.onDeviceEvent(DeviceEvent(DeviceEventType.PERMISSION_GRANTED, device("/dev/bus/usb/001/009")))
        auto.close()
    }
}
