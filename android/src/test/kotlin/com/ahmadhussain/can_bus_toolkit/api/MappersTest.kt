package com.ahmadhussain.can_bus_toolkit.api

import com.ahmadhussain.can_bus_toolkit.generated.AdapterTypeMsg
import com.ahmadhussain.can_bus_toolkit.generated.CanBusToolkitError
import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventTypeMsg
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.DeviceEvent
import com.ahmadhussain.can_bus_toolkit.model.DeviceEventType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.model.UsbDeviceInfo
import kotlinx.coroutines.CancellationException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertSame

internal class MappersTest {
    private val info = UsbDeviceInfo(
        deviceName = "/dev/bus/usb/001/002", vendorId = 0x0C72, productId = 0x000C,
        manufacturerName = "PEAK-System", productName = "PCAN-USB", serialNumber = null,
        adapterType = AdapterType.PCAN_USB, displayName = "PEAK PCAN-USB", hasPermission = true,
    )

    @Test
    fun adapterTypes_roundTrip() {
        for (t in AdapterType.values()) assertEquals(t, t.toMsg().toModel())
        assertEquals(AdapterTypeMsg.GS_USB, AdapterType.GS_USB.toMsg())
    }

    @Test
    fun deviceInfo_toMsg() {
        val msg = info.toMsg()
        assertEquals(0x0C72L, msg.vendorId)
        assertEquals(0x000CL, msg.productId)
        assertEquals("PCAN-USB", msg.productName)
        assertEquals(AdapterTypeMsg.PCAN_USB, msg.adapterType)
        assertEquals(true, msg.hasPermission)
    }

    @Test
    fun deviceEvents_toMsg() {
        val expected = mapOf(
            DeviceEventType.ATTACHED to DeviceEventTypeMsg.ATTACHED,
            DeviceEventType.DETACHED to DeviceEventTypeMsg.DETACHED,
            DeviceEventType.PERMISSION_GRANTED to DeviceEventTypeMsg.PERMISSION_GRANTED,
            DeviceEventType.PERMISSION_DENIED to DeviceEventTypeMsg.PERMISSION_DENIED,
        )
        for ((type, msg) in expected) assertEquals(msg, DeviceEvent(type, info).toMsg().type)
    }

    @Test
    fun errors_mapToWireCodes() {
        assertEquals("permissionDenied", ToolkitException(ErrorCode.PERMISSION_DENIED, "x").toPigeonError().code)
        assertEquals("alreadyOpen", ToolkitException(ErrorCode.ALREADY_OPEN, "x").toPigeonError().code)
        assertEquals("permissionDenied", SecurityException("no").toPigeonError().code)
        assertEquals("config", IllegalArgumentException("bad").toPigeonError().code)
        val other = IllegalStateException().toPigeonError()
        assertEquals("io", other.code)
        assertEquals("IllegalStateException", other.message)
        val existing = CanBusToolkitError("timeout", "t")
        assertSame(existing, existing.toPigeonError())
    }

    @Test
    fun mapErrors_wrapsButKeepsCancellation() {
        assertEquals(1, mapErrors { 1 })
        val e = assertFailsWith<CanBusToolkitError> { mapErrors { throw ToolkitException(ErrorCode.CLOSED, "c") } }
        assertEquals("closed", e.code)
        assertFailsWith<CancellationException> { mapErrors { throw CancellationException("stop") } }
    }

    @Test
    fun errorCodes_matchDartNames() {
        assertEquals(
            listOf("permissionDenied", "disconnected", "timeout", "config", "alreadyOpen", "closed", "io", "unsupported"),
            ErrorCode.values().map { it.wireName },
        )
    }
}
