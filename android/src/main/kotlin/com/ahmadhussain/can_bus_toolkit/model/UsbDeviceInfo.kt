package com.ahmadhussain.can_bus_toolkit.model

/** Snapshot of an attached, supported USB CAN adapter. */
data class UsbDeviceInfo(
    val deviceName: String,
    val vendorId: Int,
    val productId: Int,
    val manufacturerName: String?,
    val productName: String?,
    val serialNumber: String?,
    val adapterType: AdapterType,
    val displayName: String,
    val hasPermission: Boolean,
)

enum class DeviceEventType { ATTACHED, DETACHED, PERMISSION_GRANTED, PERMISSION_DENIED }

data class DeviceEvent(val type: DeviceEventType, val device: UsbDeviceInfo)
