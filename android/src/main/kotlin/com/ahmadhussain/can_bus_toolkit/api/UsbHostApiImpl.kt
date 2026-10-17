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
import com.ahmadhussain.can_bus_toolkit.logging.BackgroundLogging
import com.ahmadhussain.can_bus_toolkit.logging.LoggingRequest
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.pipeline.BusRegistry
import com.ahmadhussain.can_bus_toolkit.pipeline.SessionOwner
import com.ahmadhussain.can_bus_toolkit.usb.DeviceTable
import com.ahmadhussain.can_bus_toolkit.usb.UsbDeviceManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Pigeon host API. Pigeon runs suspend methods in `Dispatchers.Main`; anything that
 * touches USB I/O switches to `Dispatchers.IO`.
 */
internal class UsbHostApiImpl(
    private val devices: UsbDeviceManager,
    private val table: DeviceTable,
    private val registry: BusRegistry,
    private val logging: BackgroundLogging,
    /** This engine's ownership token; buses opened here are released when it detaches. */
    private val owner: SessionOwner.Engine,
) : CanUsbHostApi {

    /** Set when the engine detaches; an open still in flight then releases its bus. */
    @Volatile var disposed = false

    override fun listDevices(): List<UsbDeviceMsg> = mapErrors { devices.listDevices().map { it.toMsg() } }

    override fun hasPermission(deviceName: String): Boolean = mapErrors { devices.hasPermission(deviceName) }

    override suspend fun requestPermission(deviceName: String): Boolean =
        mapErrors { devices.requestPermission(deviceName) }

    override fun registerDevice(vendorId: Long, productId: Long, type: AdapterTypeMsg, name: String) = mapErrors {
        table.register(vendorId.toInt(), productId.toInt(), type.toModel(), name)
    }

    override suspend fun open(deviceName: String, config: CanConfigMsg, autoReconnect: Boolean): OpenResultMsg =
        mapErrors {
            withContext(Dispatchers.IO) {
                val device = devices.listDevices().firstOrNull { it.deviceName == deviceName }
                    ?: throw ToolkitException(ErrorCode.DISCONNECTED, "Device $deviceName is not attached")
                val session = registry.open(device, config.toModel(), autoReconnect, owner)
                if (disposed) {
                    session.release(owner)
                    throw ToolkitException(ErrorCode.CLOSED, "Flutter engine detached during open")
                }
                OpenResultMsg(busId = session.busId, capabilities = session.capabilities.toMsg())
            }
        }

    override suspend fun close(busId: Long) = mapErrors {
        withContext(Dispatchers.IO) {
            registry.all().firstOrNull { it.busId == busId }?.release(owner)
            Unit
        }
    }

    override suspend fun send(busId: Long, frame: FrameMsg) = mapErrors {
        val native = frame.toModel()
        registry.get(busId).send(native)
    }

    override fun startPeriodic(busId: Long, frame: FrameMsg, periodMicros: Long): Long = mapErrors {
        registry.get(busId).startPeriodic(frame.toModel(), periodMicros)
    }

    override fun stopPeriodic(busId: Long, taskId: Long) = mapErrors {
        registry.all().firstOrNull { it.busId == busId }?.stopPeriodic(taskId)
        Unit
    }

    override fun setFilters(busId: Long, filters: List<FilterMsg>) = mapErrors {
        registry.get(busId).setFilters(filters.map { it.toModel() })
    }

    override suspend fun startBackgroundLogging(request: BackgroundLoggingRequestMsg): String = mapErrors {
        withContext(Dispatchers.IO) {
            logging.start(
                LoggingRequest(
                    deviceName = request.deviceName,
                    config = request.config.toModel(),
                    filters = request.filters.map { it.toModel() },
                    fileName = request.fileName,
                    notificationTitle = request.notificationTitle,
                ),
            )
        }
    }

    override suspend fun stopBackgroundLogging(): String? = mapErrors { withContext(Dispatchers.IO) { logging.stop() } }

    override fun backgroundLoggingStatus(): BackgroundLoggingStatusMsg = mapErrors { logging.status().toMsg() }

    override suspend fun logDirectory(): String = mapErrors {
        withContext(Dispatchers.IO) { logging.logDirectory().absolutePath }
    }

    override suspend fun resetEngine() = mapErrors {
        withContext(Dispatchers.IO) { registry.releaseAll(owner) }
    }
}
