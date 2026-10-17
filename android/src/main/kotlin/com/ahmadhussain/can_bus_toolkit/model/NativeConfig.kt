package com.ahmadhussain.can_bus_toolkit.model

/** Bus configuration. [bitrate] in bit/s, one of [SUPPORTED_BITRATES]. */
data class NativeConfig(val bitrate: Int, val listenOnly: Boolean = false, val loopback: Boolean = false) {
    companion object {
        val SUPPORTED_BITRATES = listOf(10000, 20000, 50000, 100000, 125000, 250000, 500000, 800000, 1000000)
    }

    fun validate() {
        if (bitrate !in SUPPORTED_BITRATES) throw ToolkitException(ErrorCode.CONFIG, "Unsupported bitrate $bitrate")
    }
}
