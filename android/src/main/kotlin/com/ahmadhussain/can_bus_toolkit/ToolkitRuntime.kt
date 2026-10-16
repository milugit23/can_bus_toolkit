package com.ahmadhussain.can_bus_toolkit

import com.ahmadhussain.can_bus_toolkit.usb.DeviceTable

/**
 * Process-wide state shared by every Flutter engine and, from phase 6, the background
 * logging service. Device registrations therefore survive hot restart.
 */
internal object ToolkitRuntime {
    val deviceTable = DeviceTable()
}
