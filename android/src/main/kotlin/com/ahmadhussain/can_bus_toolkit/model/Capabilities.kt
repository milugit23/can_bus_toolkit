package com.ahmadhussain.can_bus_toolkit.model

/** What an adapter can do. Static defaults per type; gs_usb refines them at open time. */
data class Capabilities(
    val listenOnly: Boolean,
    val loopback: Boolean,
    val errorCounters: Boolean,
    val hardwareTimestamps: Boolean,
    val busState: Boolean,
    val bitrates: List<Int> = NativeConfig.SUPPORTED_BITRATES,
    val isExperimental: Boolean,
) {
    /** Throws CONFIG if [config] asks for something this adapter cannot do. */
    fun check(config: NativeConfig) {
        config.validate()
        if (config.bitrate !in bitrates) throw ToolkitException(ErrorCode.CONFIG, "Bitrate ${config.bitrate} not supported")
        if (config.listenOnly && !listenOnly) throw ToolkitException(ErrorCode.CONFIG, "Listen-only not supported by this adapter")
        if (config.loopback && !loopback) throw ToolkitException(ErrorCode.CONFIG, "Loopback not supported by this adapter")
    }

    companion object {
        fun forType(type: AdapterType): Capabilities = when (type) {
            // Listen-only needs PCAN-USB firmware revision > 3; checked again at open.
            AdapterType.PCAN_USB -> Capabilities(
                listenOnly = true, loopback = false, errorCounters = true,
                hardwareTimestamps = true, busState = true, isExperimental = false,
            )
            AdapterType.SLCAN -> Capabilities(
                listenOnly = true, loopback = false, errorCounters = false,
                hardwareTimestamps = false, busState = false, isExperimental = true,
            )
            AdapterType.GS_USB -> Capabilities(
                listenOnly = true, loopback = true, errorCounters = true,
                hardwareTimestamps = true, busState = true, isExperimental = true,
            )
        }
    }
}
