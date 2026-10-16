package com.ahmadhussain.can_bus_toolkit.model

/** CAN adapter protocol families supported by the plugin. */
enum class AdapterType(val isExperimental: Boolean) {
    PCAN_USB(isExperimental = false),
    SLCAN(isExperimental = true),
    GS_USB(isExperimental = true),
}
