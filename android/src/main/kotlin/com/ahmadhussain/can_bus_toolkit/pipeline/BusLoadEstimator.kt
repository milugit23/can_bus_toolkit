package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

/**
 * Frame bit length and bus load. Same formula as Dart `CanBusLoad`: 47 + 8n (11-bit) /
 * 67 + 8n (29-bit) bits plus worst-case stuff bits floor((s - 1) / 4) over the stuffable
 * s = 34 + 8n / 54 + 8n bits. Remote frames have no data field; error frames count as an
 * empty standard frame.
 */
object BusLoadEstimator {
    fun bitsFor(isExtended: Boolean, dataLength: Int): Int {
        val dataBits = 8 * dataLength
        val base = (if (isExtended) 67 else 47) + dataBits
        val stuffable = (if (isExtended) 54 else 34) + dataBits
        return base + (stuffable - 1) / 4
    }

    fun frameBits(frame: NativeFrame): Int = when {
        frame.isError -> bitsFor(false, 0)
        else -> bitsFor(frame.isExtended, if (frame.isRtr) 0 else frame.data.size)
    }

    fun percent(bits: Long, bitrate: Int, windowNanos: Long): Double {
        if (windowNanos <= 0 || bitrate <= 0) return 0.0
        val capacity = bitrate.toDouble() * windowNanos / 1e9
        return (bits / capacity * 100).coerceIn(0.0, 100.0)
    }
}
