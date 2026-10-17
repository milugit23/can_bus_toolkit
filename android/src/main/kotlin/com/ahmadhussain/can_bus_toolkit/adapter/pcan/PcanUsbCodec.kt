package com.ahmadhussain.can_bus_toolkit.adapter.pcan

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

/**
 * PEAK PCAN-USB (0C72:000C) wire format. Pure Kotlin.
 *
 * Commands are 16-byte packets on EP 0x01: function, number, 14 argument bytes.
 * TX is one 64-byte packet per frame on EP 0x02. RX packets (EP 0x82, 64 bytes) hold
 * a message type, a record count and records. Each record starts with a status/length
 * byte: DLC (bits 0-3), RTR 0x10, extended ID 0x20, status record 0x40, timestamp 0x80.
 *
 * Bitrate table, init sequence and TX layout are ported from the reference app.
 * Status-record and timestamp decoding follow the published protocol behaviour and are
 * marked for hardware verification (docs/PLAN.md Q1).
 */
object PcanUsbCodec {
    const val EP_CMD_OUT = 0x01
    const val EP_MSG_OUT = 0x02
    const val EP_MSG_IN = 0x82

    const val CMD_LEN = 16
    const val RX_PACKET_SIZE = 64
    const val TX_PACKET_SIZE = 64

    const val CMD_BITRATE = 0x01
    const val CMD_SET_BUS = 0x03
    const val CMD_EXT_VCC = 0x0A
    const val CMD_ERR_FR = 0x0B
    const val CMD_SET = 0x02
    const val BUS_XCVER = 0x02
    const val BUS_SILENT_MODE = 0x03

    /** Bus-event reporting of RX and TX error counters. */
    const val ERR_FR_COUNTERS = 0x06

    const val SL_DLC_MASK = 0x0F
    const val SL_RTR = 0x10
    const val SL_EXT_ID = 0x20
    const val SL_INTERNAL = 0x40
    const val SL_TIMESTAMP = 0x80

    const val MSG_TX_CAN = 0x02
    private const val ID_FLAG_SRR = 0x01

    const val REC_ERROR = 1
    const val REC_ANALOG = 2
    const val REC_BUSLOAD = 3
    const val REC_TS = 4
    const val REC_BUSEVT = 5

    const val ERROR_RXQOVR = 0x02
    const val ERROR_BUS_LIGHT = 0x04
    const val ERROR_BUS_HEAVY = 0x08
    const val ERROR_BUS_OFF = 0x10
    const val ERROR_QOVR = 0x40

    /** BTR1, BTR0 per bitrate, as in the reference app (16 MHz, SJW 1, 75 % sample point). */
    private val BTR = mapOf(
        10000 to (0x3A to 0x31),
        20000 to (0x3A to 0x18),
        50000 to (0x3A to 0x09),
        100000 to (0x3A to 0x04),
        125000 to (0x3A to 0x03),
        250000 to (0x3A to 0x01),
        500000 to (0x3A to 0x00),
        800000 to (0x16 to 0x00),
        1000000 to (0x14 to 0x00),
    )

    fun command(function: Int, number: Int, args: ByteArray = ByteArray(0)): ByteArray {
        require(args.size <= CMD_LEN - 2) { "Too many command arguments" }
        val buf = ByteArray(CMD_LEN)
        buf[0] = function.toByte()
        buf[1] = number.toByte()
        args.copyInto(buf, 2)
        return buf
    }

    /** Arguments are BTR1 then BTR0. */
    fun bitrateCommand(bitrate: Int): ByteArray {
        val (btr1, btr0) = BTR[bitrate] ?: throw IllegalArgumentException("Unsupported bitrate $bitrate")
        return command(CMD_BITRATE, CMD_SET, byteArrayOf(btr1.toByte(), btr0.toByte()))
    }

    fun busCommand(on: Boolean) = command(CMD_SET_BUS, BUS_XCVER, byteArrayOf(if (on) 1 else 0))

    fun silentCommand(on: Boolean) = command(CMD_SET_BUS, BUS_SILENT_MODE, byteArrayOf(if (on) 1 else 0))

    fun extVccCommand(on: Boolean) = command(CMD_EXT_VCC, CMD_SET, byteArrayOf(if (on) 1 else 0))

    fun errorReportCommand(mask: Int = ERR_FR_COUNTERS) = command(CMD_ERR_FR, CMD_SET, byteArrayOf(mask.toByte()))

    /** One TX packet; the last byte carries [counter] (low 8 bits). */
    fun encodeTx(frame: NativeFrame, counter: Int): ByteArray {
        require(!frame.isError) { "Error frames cannot be sent" }
        val buf = ByteArray(TX_PACKET_SIZE)
        buf[0] = MSG_TX_CAN.toByte()
        buf[1] = 1
        var sl = frame.dlc and SL_DLC_MASK
        if (frame.isRtr) sl = sl or SL_RTR
        var ptr = 3
        if (frame.isExtended) {
            sl = sl or SL_EXT_ID
            val raw = (frame.id.toLong() and 0x1FFFFFFFL) shl 3
            for (i in 0 until 4) buf[ptr++] = ((raw shr (8 * i)) and 0xFF).toByte()
        } else {
            val raw = (frame.id and 0x7FF) shl 5
            buf[ptr++] = (raw and 0xFF).toByte()
            buf[ptr++] = ((raw shr 8) and 0xFF).toByte()
        }
        buf[2] = sl.toByte()
        if (!frame.isRtr) frame.data.copyInto(buf, ptr, 0, frame.dlc)
        buf[TX_PACKET_SIZE - 1] = (counter and 0xFF).toByte()
        return buf
    }

    sealed class Record {
        /** [ts16] is the reconstructed 16-bit tick count, or null if the record had none. */
        class Data(
            val id: Int, val isExtended: Boolean, val isRtr: Boolean, val dlc: Int,
            val data: ByteArray, val ts16: Int?,
        ) : Record()

        data class Error(val flags: Int, val ts16: Int?) : Record()

        /** Error counters reported by a bus event. */
        data class BusEvent(val rxErrors: Int, val txErrors: Int, val ts16: Int?) : Record()

        data class BusLoad(val percent: Int) : Record()

        data class TimeSync(val ts16: Int) : Record()

        data class Other(val function: Int, val number: Int) : Record()
    }

    /** Result of decoding one packet. [truncated] is true if decoding stopped early. */
    class Packet(val records: List<Record>, val truncated: Boolean)

    /**
     * Decodes one RX packet. Never throws; malformed or truncated input yields the records
     * decoded so far with [Packet.truncated] set.
     *
     * Timestamps: the first timestamped item of a packet carries a 16-bit tick count, every
     * later one only the low byte; a smaller low byte means the high byte incremented.
     */
    fun decodeRx(buf: ByteArray, len: Int): Packet {
        val records = mutableListOf<Record>()
        val end = minOf(len, buf.size)
        if (end < 2) return Packet(records, truncated = end != 0)
        val count = buf[1].toInt() and 0xFF
        var ptr = 2
        var tsIndex = 0
        var ts16 = 0
        var prevTs8 = 0

        fun u8(i: Int) = buf[i].toInt() and 0xFF

        fun readTs(): Int? {
            if (tsIndex == 0) {
                if (ptr + 2 > end) return null
                ts16 = u8(ptr) or (u8(ptr + 1) shl 8)
                prevTs8 = ts16 and 0xFF
                ptr += 2
            } else {
                if (ptr + 1 > end) return null
                val ts8 = u8(ptr++)
                if (ts8 < prevTs8) ts16 = (ts16 + 0x100) and 0xFFFF
                ts16 = (ts16 and 0xFF00) or ts8
                prevTs8 = ts8
            }
            tsIndex++
            return ts16
        }

        for (i in 0 until count) {
            if (ptr >= end) return Packet(records, truncated = true)
            val sl = u8(ptr++)
            val dlc = sl and SL_DLC_MASK
            if (sl and SL_INTERNAL != 0) {
                if (ptr + 2 > end) return Packet(records, truncated = true)
                val function = u8(ptr)
                val number = u8(ptr + 1)
                ptr += 2
                var ts: Int? = null
                if (sl and SL_TIMESTAMP != 0) ts = readTs() ?: return Packet(records, truncated = true)
                val payload = ptr
                val consumed = when (function) {
                    REC_ANALOG -> 2
                    REC_BUSLOAD -> 1
                    else -> dlc
                }
                if (payload + consumed > end) return Packet(records, truncated = true)
                records += when (function) {
                    REC_ERROR -> Record.Error(number, ts)
                    REC_BUSLOAD -> Record.BusLoad(u8(payload))
                    REC_BUSEVT -> if ((number == 0x00 || number == 0x80) && consumed >= 3) {
                        Record.BusEvent(rxErrors = u8(payload + 1), txErrors = u8(payload + 2), ts16 = ts)
                    } else {
                        Record.Other(function, number)
                    }
                    REC_TS -> if (payload + 2 <= end) {
                        Record.TimeSync(u8(payload) or (u8(payload + 1) shl 8))
                    } else {
                        return Packet(records, truncated = true)
                    }
                    else -> Record.Other(function, number)
                }
                ptr = payload + consumed
                continue
            }

            val isExt = sl and SL_EXT_ID != 0
            val isRtr = sl and SL_RTR != 0
            val rawId: Long
            if (isExt) {
                if (ptr + 4 > end) return Packet(records, truncated = true)
                rawId = (u8(ptr).toLong()) or (u8(ptr + 1).toLong() shl 8) or
                    (u8(ptr + 2).toLong() shl 16) or (u8(ptr + 3).toLong() shl 24)
                ptr += 4
            } else {
                if (ptr + 2 > end) return Packet(records, truncated = true)
                rawId = (u8(ptr) or (u8(ptr + 1) shl 8)).toLong()
                ptr += 2
            }
            val id = if (isExt) (rawId ushr 3).toInt() and 0x1FFFFFFF else (rawId ushr 5).toInt() and 0x7FF
            // A data record always carries a timestamp, whatever the TIMESTAMP flag says.
            val ts = readTs() ?: return Packet(records, truncated = true)
            val length = minOf(dlc, 8)
            val data: ByteArray
            if (isRtr) {
                // Remote frames carry no data bytes. The reference skipped dlc bytes here,
                // which desynchronised every following record (PLAN.md Q5).
                data = ByteArray(0)
            } else {
                if (ptr + dlc > end) return Packet(records, truncated = true)
                data = buf.copyOfRange(ptr, ptr + length)
                ptr += dlc
                // Self-received frames (SRR flag) carry one extra writer byte.
                if (rawId.toInt() and ID_FLAG_SRR != 0) ptr++
            }
            records += Record.Data(id, isExt, isRtr, length, data, ts)
        }
        return Packet(records, truncated = false)
    }
}

/**
 * Extends PCAN-USB 16-bit tick counts (42.667 us, wraps every ~2.8 s) to a monotonic
 * microsecond timeline. The host clock decides how many wraps happened across long gaps.
 */
class PcanTimestampTracker {
    private var lastTicks = -1L
    private var lastHostNanos = 0L
    private var originTicks = 0L

    /** Microseconds since the first tick seen. */
    fun toMicros(ts16: Int, hostNanos: Long): Long {
        val ticks16 = (ts16 and 0xFFFF).toLong()
        if (lastTicks < 0) {
            lastTicks = ticks16
            originTicks = ticks16
            lastHostNanos = hostNanos
            return 0
        }
        var candidate = lastTicks + ((ticks16 - (lastTicks and 0xFFFF)) and 0xFFFF)
        val hostTicks = ((hostNanos - lastHostNanos).coerceAtLeast(0) / NANOS_PER_TICK).toLong()
        val expected = lastTicks + hostTicks
        while (candidate + WRAP / 2 < expected) candidate += WRAP
        lastTicks = candidate
        lastHostNanos = hostNanos
        return ticksToMicros(candidate - originTicks)
    }

    companion object {
        const val WRAP = 0x10000L
        // 44739243 / 2^20 us per tick, i.e. 42.6667 us.
        private const val TICK_NUM = 44739243L
        private const val TICK_DEN = 1L shl 20
        private const val NANOS_PER_TICK = TICK_NUM * 1000.0 / TICK_DEN

        fun ticksToMicros(ticks: Long): Long =
            (ticks shr 20) * TICK_NUM + (((ticks and (TICK_DEN - 1)) * TICK_NUM) shr 20)
    }
}
