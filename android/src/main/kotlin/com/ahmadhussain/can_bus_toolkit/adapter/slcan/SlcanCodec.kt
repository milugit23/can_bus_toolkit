package com.ahmadhussain.can_bus_toolkit.adapter.slcan

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

/**
 * SLCAN (Lawicel ASCII) commands and a streaming decoder. Pure Kotlin.
 *
 * Commands from the reference app: `S0`-`S8`, `O`, `C`, `t`, `T`. Added from the
 * Lawicel description (EXPERIMENTAL): `L` (listen-only open), `r`/`R` (remote frames),
 * `F` (status flags) and parsing of received frames. Responses: CR = OK, BEL = error,
 * `z`/`Z` = transmit acknowledged.
 */
object SlcanCodec {
    const val CR = '\r'.code
    const val BEL = 0x07
    const val MAX_LINE = 64

    const val STATUS_RX_FIFO_FULL = 0x01
    const val STATUS_TX_FIFO_FULL = 0x02
    const val STATUS_ERROR_WARNING = 0x04
    const val STATUS_DATA_OVERRUN = 0x08
    const val STATUS_ERROR_PASSIVE = 0x20
    const val STATUS_ARBITRATION_LOST = 0x40
    const val STATUS_BUS_ERROR = 0x80

    private val SPEEDS = listOf(10000, 20000, 50000, 100000, 125000, 250000, 500000, 800000, 1000000)

    fun bitrate(bitrate: Int): String {
        val index = SPEEDS.indexOf(bitrate)
        require(index >= 0) { "Unsupported bitrate: $bitrate" }
        return "S$index\r"
    }

    const val OPEN = "O\r"
    const val OPEN_LISTEN_ONLY = "L\r"
    const val CLOSE = "C\r"
    const val STATUS = "F\r"

    /** `tiiildd..`, `Tiiiiiiiildd..`, `riiil` or `Riiiiiiiil`, terminated by CR. */
    fun encodeFrame(frame: NativeFrame): String {
        require(!frame.isError) { "Error frames cannot be sent" }
        val sb = StringBuilder(32)
        if (frame.isExtended) {
            sb.append(if (frame.isRtr) 'R' else 'T').append("%08X".format(frame.id))
        } else {
            sb.append(if (frame.isRtr) 'r' else 't').append("%03X".format(frame.id))
        }
        sb.append(frame.dlc)
        if (!frame.isRtr) for (i in 0 until frame.dlc) sb.append("%02X".format(frame.data[i].toInt() and 0xFF))
        return sb.append('\r').toString()
    }

    sealed class Event {
        /** [timestampMs] is the optional 0-59999 ms adapter timestamp. */
        class Frame(val frame: NativeFrame, val timestampMs: Int?) : Event()
        object Ok : Event()
        object Error : Event()
        object TxAck : Event()
        data class Status(val flags: Int) : Event()
        data class Other(val line: String) : Event()
        data class Malformed(val line: String) : Event()
    }

    /** Splits a byte stream into events. Lines may arrive split across any number of reads. */
    class Decoder {
        private val line = StringBuilder(MAX_LINE)
        private var overflowed = false

        fun feed(buf: ByteArray, len: Int): List<Event> {
            val out = ArrayList<Event>(4)
            for (i in 0 until len) {
                val c = buf[i].toInt() and 0xFF
                when (c) {
                    BEL -> {
                        line.setLength(0)
                        overflowed = false
                        out += Event.Error
                    }
                    CR -> {
                        if (overflowed) {
                            out += Event.Malformed(line.toString())
                        } else {
                            out += parseLine(line.toString())
                        }
                        line.setLength(0)
                        overflowed = false
                    }
                    '\n'.code -> Unit
                    else -> {
                        if (line.length >= MAX_LINE) {
                            overflowed = true
                        } else {
                            line.append(c.toChar())
                        }
                    }
                }
            }
            return out
        }
    }

    fun parseLine(text: String): Event {
        if (text.isEmpty()) return Event.Ok
        return when (text[0]) {
            't' -> parseFrame(text, idDigits = 3, rtr = false)
            'T' -> parseFrame(text, idDigits = 8, rtr = false)
            'r' -> parseFrame(text, idDigits = 3, rtr = true)
            'R' -> parseFrame(text, idDigits = 8, rtr = true)
            'z', 'Z' -> if (text.length == 1) Event.TxAck else Event.Other(text)
            'F' -> hex(text, 1, 2)?.takeIf { text.length == 3 }?.let { Event.Status(it) } ?: Event.Malformed(text)
            else -> Event.Other(text)
        }
    }

    private fun parseFrame(text: String, idDigits: Int, rtr: Boolean): Event {
        val malformed = Event.Malformed(text)
        val dlcPos = 1 + idDigits
        if (text.length < dlcPos + 1) return malformed
        val id = hex(text, 1, idDigits) ?: return malformed
        val maxId = if (idDigits == 8) 0x1FFFFFFF else 0x7FF
        if (id > maxId) return malformed
        val dlc = text[dlcPos].digitToIntOrNull() ?: return malformed
        if (dlc > 8) return malformed
        val dataChars = if (rtr) 0 else dlc * 2
        val base = dlcPos + 1 + dataChars
        val timestampMs = when (text.length) {
            base -> null
            base + 4 -> hex(text, base, 4) ?: return malformed
            else -> return malformed
        }
        val data = ByteArray(if (rtr) 0 else dlc)
        for (i in data.indices) data[i] = (hex(text, dlcPos + 1 + i * 2, 2) ?: return malformed).toByte()
        val frame = NativeFrame(id = id, data = data, dlc = dlc, isExtended = idDigits == 8, isRtr = rtr)
        return Event.Frame(frame, timestampMs)
    }

    private fun hex(text: String, start: Int, count: Int): Int? {
        if (start + count > text.length) return null
        var v = 0
        for (i in start until start + count) {
            val d = Character.digit(text[i], 16)
            if (d < 0) return null
            v = (v shl 4) or d
        }
        return v
    }
}
