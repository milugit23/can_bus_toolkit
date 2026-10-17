package com.ahmadhussain.can_bus_toolkit.api

import com.ahmadhussain.can_bus_toolkit.generated.AdapterTypeMsg
import com.ahmadhussain.can_bus_toolkit.generated.BackgroundLoggingStatusMsg
import com.ahmadhussain.can_bus_toolkit.generated.BusStateEventMsg
import com.ahmadhussain.can_bus_toolkit.generated.BusStateMsg
import com.ahmadhussain.can_bus_toolkit.generated.CanConfigMsg
import com.ahmadhussain.can_bus_toolkit.generated.FilterMsg
import com.ahmadhussain.can_bus_toolkit.generated.FrameBatchMsg
import com.ahmadhussain.can_bus_toolkit.generated.FrameMsg
import com.ahmadhussain.can_bus_toolkit.generated.StatisticsMsg
import com.ahmadhussain.can_bus_toolkit.logging.LoggingStatus
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.pipeline.BusStateEvent
import com.ahmadhussain.can_bus_toolkit.pipeline.BusStatistics
import com.ahmadhussain.can_bus_toolkit.pipeline.FrameBatch
import com.ahmadhussain.can_bus_toolkit.pipeline.NativeFilter
import com.ahmadhussain.can_bus_toolkit.generated.CanBusToolkitError
import com.ahmadhussain.can_bus_toolkit.generated.CapabilitiesMsg
import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventMsg
import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventTypeMsg
import com.ahmadhussain.can_bus_toolkit.generated.UsbDeviceMsg
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.DeviceEvent
import com.ahmadhussain.can_bus_toolkit.model.DeviceEventType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.model.UsbDeviceInfo

internal fun AdapterType.toMsg(): AdapterTypeMsg = when (this) {
    AdapterType.PCAN_USB -> AdapterTypeMsg.PCAN_USB
    AdapterType.SLCAN -> AdapterTypeMsg.SLCAN
    AdapterType.GS_USB -> AdapterTypeMsg.GS_USB
}

internal fun AdapterTypeMsg.toModel(): AdapterType = when (this) {
    AdapterTypeMsg.PCAN_USB -> AdapterType.PCAN_USB
    AdapterTypeMsg.SLCAN -> AdapterType.SLCAN
    AdapterTypeMsg.GS_USB -> AdapterType.GS_USB
}

internal fun UsbDeviceInfo.toMsg() = UsbDeviceMsg(
    deviceName = deviceName,
    vendorId = vendorId.toLong(),
    productId = productId.toLong(),
    manufacturerName = manufacturerName,
    productName = productName,
    serialNumber = serialNumber,
    adapterType = adapterType.toMsg(),
    displayName = displayName,
    hasPermission = hasPermission,
)

internal fun DeviceEvent.toMsg() = DeviceEventMsg(
    type = when (type) {
        DeviceEventType.ATTACHED -> DeviceEventTypeMsg.ATTACHED
        DeviceEventType.DETACHED -> DeviceEventTypeMsg.DETACHED
        DeviceEventType.PERMISSION_GRANTED -> DeviceEventTypeMsg.PERMISSION_GRANTED
        DeviceEventType.PERMISSION_DENIED -> DeviceEventTypeMsg.PERMISSION_DENIED
    },
    device = device.toMsg(),
)

/** Converts any failure into the Pigeon error type with a code Dart understands. */
internal fun Throwable.toPigeonError(): CanBusToolkitError = when (this) {
    is CanBusToolkitError -> this
    is ToolkitException -> CanBusToolkitError(code.wireName, message, null)
    is SecurityException -> CanBusToolkitError(ErrorCode.PERMISSION_DENIED.wireName, message, null)
    is IllegalArgumentException -> CanBusToolkitError(ErrorCode.CONFIG.wireName, message, null)
    else -> CanBusToolkitError(ErrorCode.IO.wireName, message ?: javaClass.simpleName, null)
}

internal inline fun <T> mapErrors(block: () -> T): T =
    try {
        block()
    } catch (e: Throwable) {
        if (e is kotlinx.coroutines.CancellationException) throw e
        throw e.toPigeonError()
    }

internal fun Capabilities.toMsg() =
    CapabilitiesMsg(
        listenOnly = listenOnly,
        loopback = loopback,
        errorCounters = errorCounters,
        hardwareTimestamps = hardwareTimestamps,
        busState = busState,
        bitrates = bitrates.map { it.toLong() },
        isExperimental = isExperimental,
    )

internal fun CanConfigMsg.toModel() = NativeConfig(bitrate.toInt(), listenOnly, loopback)

internal fun FrameMsg.toModel() = NativeFrame(
    id = id.toInt(), data = if (isRtr) ByteArray(0) else data, dlc = dlc.toInt(), isExtended = isExtended, isRtr = isRtr,
)

internal fun FilterMsg.toModel() = NativeFilter(id.toInt(), mask.toInt(), isExtended)

internal fun FrameBatch.toMsg() = FrameBatchMsg(busId = busId, packed = packed, count = count.toLong(), dropped = dropped)

internal fun BusState.toMsg(): BusStateMsg = when (this) {
    BusState.CONNECTING -> BusStateMsg.CONNECTING
    BusState.ACTIVE -> BusStateMsg.ACTIVE
    BusState.ERROR_WARNING -> BusStateMsg.ERROR_WARNING
    BusState.ERROR_PASSIVE -> BusStateMsg.ERROR_PASSIVE
    BusState.BUS_OFF -> BusStateMsg.BUS_OFF
    BusState.DISCONNECTED -> BusStateMsg.DISCONNECTED
}

internal fun BusStateEvent.toMsg() = BusStateEventMsg(
    busId = busId, state = state.toMsg(), txErrors = counters?.tx?.toLong(), rxErrors = counters?.rx?.toLong(), reason = reason,
)

internal fun BusStatistics.toMsg(): StatisticsMsg {
    val keys = perIdRates.keys.toList()
    return StatisticsMsg(
        busId = busId, intervalMs = intervalMs, framesPerSecond = framesPerSecond, busLoadPercent = busLoadPercent,
        rxFrames = rxFrames, txFrames = txFrames, errorFrames = errorFrames, dropped = dropped,
        perIdKeys = keys, perIdRates = keys.map { perIdRates.getValue(it) },
    )
}

internal fun LoggingStatus.toMsg() = BackgroundLoggingStatusMsg(
    isRunning = isRunning, filePath = filePath, framesWritten = framesWritten, startedAtEpochMs = startedAtEpochMs,
)
