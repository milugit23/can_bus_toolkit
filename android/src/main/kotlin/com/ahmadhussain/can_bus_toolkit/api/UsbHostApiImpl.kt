package com.ahmadhussain.can_bus_toolkit.api

import com.ahmadhussain.can_bus_toolkit.generated.AdapterTypeMsg
import com.ahmadhussain.can_bus_toolkit.generated.BackgroundLoggingRequestMsg
import com.ahmadhussain.can_bus_toolkit.generated.BackgroundLoggingStatusMsg
import com.ahmadhussain.can_bus_toolkit.generated.CanConfigMsg
import com.ahmadhussain.can_bus_toolkit.generated.CanUsbHostApi
import com.ahmadhussain.can_bus_toolkit.generated.FilterMsg
import com.ahmadhussain.can_bus_toolkit.generated.FrameMsg
import com.ahmadhussain.can_bus_toolkit.generated.OpenResultMsg
import com.ahmadhussain.can_bus_toolkit.generated.UsbDeviceMsg
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.usb.DeviceTable
import com.ahmadhussain.can_bus_toolkit.usb.UsbDeviceManager

/**
 * Pigeon host API. Pigeon calls these on the main thread (suspend functions run in
 * `Dispatchers.Main`); anything that blocks on USB I/O must switch to `Dispatchers.IO`.
 * Bus methods are implemented in phases 5-7.
 */
internal class UsbHostApiImpl(
    private val devices: UsbDeviceManager,
    private val table: DeviceTable,
) : CanUsbHostApi {

    override fun listDevices(): List<UsbDeviceMsg> = mapErrors { devices.listDevices().map { it.toMsg() } }

    override fun hasPermission(deviceName: String): Boolean = mapErrors { devices.hasPermission(deviceName) }

    override suspend fun requestPermission(deviceName: String): Boolean =
        mapErrors { devices.requestPermission(deviceName) }

    override fun registerDevice(vendorId: Long, productId: Long, type: AdapterTypeMsg, name: String) = mapErrors {
        table.register(vendorId.toInt(), productId.toInt(), type.toModel(), name)
    }

    override suspend fun open(deviceName: String, config: CanConfigMsg, autoReconnect: Boolean): OpenResultMsg =
        notYet("open")

    override suspend fun close(busId: Long) = notYet("close")

    override suspend fun send(busId: Long, frame: FrameMsg) = notYet("send")

    override fun startPeriodic(busId: Long, frame: FrameMsg, periodMicros: Long): Long = notYet("startPeriodic")

    override fun stopPeriodic(busId: Long, taskId: Long) = notYet("stopPeriodic")

    override fun setFilters(busId: Long, filters: List<FilterMsg>) = notYet("setFilters")

    override suspend fun startBackgroundLogging(request: BackgroundLoggingRequestMsg): String =
        notYet("startBackgroundLogging")

    override suspend fun stopBackgroundLogging(): String? = notYet("stopBackgroundLogging")

    override fun backgroundLoggingStatus(): BackgroundLoggingStatusMsg = notYet("backgroundLoggingStatus")

    override fun logDirectory(): String = notYet("logDirectory")

    private fun notYet(method: String): Nothing =
        throw ToolkitException(ErrorCode.UNSUPPORTED, "$method is not implemented yet").toPigeonError()
}
