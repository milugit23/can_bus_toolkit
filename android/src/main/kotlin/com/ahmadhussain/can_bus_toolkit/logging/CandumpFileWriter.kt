package com.ahmadhussain.can_bus_toolkit.logging

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import java.io.Writer

/**
 * candump -L lines: `(seconds.micros) iface ID#DATA`. Same format as the Dart
 * `CandumpLogWriter`: 3-digit standard IDs, 8-digit extended IDs, error frames with
 * bit 29 set, `R`/`Rn` for remote frames. Not thread-safe.
 */
class CandumpFileWriter(
    private val out: Writer,
    private val startEpochMicros: Long,
    private val iface: String = "can0",
) {
    fun write(frame: NativeFrame) {
        out.write(format(frame, startEpochMicros, iface))
        out.write('\n'.code)
    }

    fun flush() = out.flush()

    fun close() = out.close()

    companion object {
        private const val HEX = "0123456789ABCDEF"

        fun format(frame: NativeFrame, startEpochMicros: Long, iface: String): String {
            val t = startEpochMicros + frame.timestampMicros
            val sb = StringBuilder(48)
            sb.append('(').append(t / 1_000_000).append('.')
            val frac = (t % 1_000_000).toString()
            repeat(6 - frac.length) { sb.append('0') }
            sb.append(frac).append(") ").append(iface).append(' ')
            val id = when {
                frame.isError -> "%08X".format(frame.id or 0x20000000)
                frame.isExtended -> "%08X".format(frame.id)
                else -> "%03X".format(frame.id)
            }
            sb.append(id).append('#')
            if (frame.isRtr) {
                sb.append('R')
                if (frame.dlc > 0) sb.append(frame.dlc)
            } else {
                for (b in frame.data) {
                    val v = b.toInt() and 0xFF
                    sb.append(HEX[v shr 4]).append(HEX[v and 0xF])
                }
            }
            return sb.toString()
        }
    }
}
