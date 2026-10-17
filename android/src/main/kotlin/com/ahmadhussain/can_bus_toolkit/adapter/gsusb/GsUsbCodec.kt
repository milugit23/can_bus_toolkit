package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.CanErrors
import com.ahmadhussain.can_bus_toolkit.model.ErrorCounters
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * gs_usb / candleLight wire format (EXPERIMENTAL). Struct layouts and constants follow
 * candleLight_fw `include/gs_usb.h` (MIT). All fields are little-endian.
 */
object GsUsbCodec {
    const val EP_IN = 0x81
    const val EP_OUT = 0x02

    /** Vendor request to the interface, host to device / device to host. */
    const val REQUEST_OUT = 0x41
    const val REQUEST_IN = 0xC1

    const val BREQ_HOST_FORMAT = 0
    const val BREQ_BITTIMING = 1
    const val BREQ_MODE = 2
    const val BREQ_BT_CONST = 4
    const val BREQ_DEVICE_CONFIG = 5

    const val MODE_RESET = 0
    const val MODE_START = 1

    const val FEATURE_LISTEN_ONLY = 1 shl 0
    const val FEATURE_LOOP_BACK = 1 shl 1
    const val FEATURE_HW_TIMESTAMP = 1 shl 4

    const val FLAG_OVERFLOW = 1 shl 0

    const val CAN_EFF_FLAG = 0x80000000.toInt()
    const val CAN_RTR_FLAG = 0x40000000
    const val CAN_ERR_FLAG = 0x20000000
    const val CAN_EFF_MASK = 0x1FFFFFFF
    const val CAN_SFF_MASK = 0x7FF

    const val ECHO_ID_RX = -1 // 0xFFFFFFFF

    const val HOST_FORMAT_LE = 0x0000BEEF
    const val FRAME_SIZE = 20
    const val FRAME_SIZE_TS = 24
    const val DEVICE_CONFIG_SIZE = 12
    const val BT_CONST_SIZE = 40

    data class DeviceConfig(val channelCount: Int, val swVersion: Int, val hwVersion: Int)

    data class BtConst(val features: Int, val timing: BitTimingConst)

    class HostFrame(
        val echoId: Int,
        val canId: Int,
        val dlc: Int,
        val channel: Int,
        val flags: Int,
        val data: ByteArray,
        val timestampUs: Long?,
    )

    private fun le(size: Int): ByteBuffer = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)

    private fun wrap(buf: ByteArray, offset: Int = 0, length: Int = buf.size - offset): ByteBuffer =
        ByteBuffer.wrap(buf, offset, length).order(ByteOrder.LITTLE_ENDIAN)

    fun hostConfig(): ByteArray = le(4).putInt(HOST_FORMAT_LE).array()

    fun parseDeviceConfig(buf: ByteArray): DeviceConfig {
        require(buf.size >= DEVICE_CONFIG_SIZE) { "device_config too short: ${buf.size}" }
        val b = wrap(buf)
        return DeviceConfig(channelCount = (buf[3].toInt() and 0xFF) + 1, swVersion = b.getInt(4), hwVersion = b.getInt(8))
    }

    fun parseBtConst(buf: ByteArray): BtConst {
        require(buf.size >= BT_CONST_SIZE) { "bt_const too short: ${buf.size}" }
        val b = wrap(buf)
        val features = b.getInt(0)
        val v = IntArray(9) { b.getInt(4 + it * 4) }
        // A broken or hostile device must not be able to make bit timing search run for
        // billions of iterations; reject values outside what real CAN controllers use.
        require(
            v[0] in 1..200_000_000 &&
                v[1] in 1..256 && v[2] in v[1]..256 &&
                v[3] in 1..128 && v[4] in v[3]..128 &&
                v[5] in 1..128 &&
                v[6] in 1..1024 && v[7] in v[6]..1024 && v[8] in 1..1024,
        ) { "bt_const out of range" }
        return BtConst(features, BitTimingConst(v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8]))
    }

    fun bitTiming(t: BitTiming): ByteArray =
        le(20).putInt(t.propSeg).putInt(t.phaseSeg1).putInt(t.phaseSeg2).putInt(t.sjw).putInt(t.brp).array()

    fun mode(mode: Int, flags: Int): ByteArray = le(8).putInt(mode).putInt(flags).array()

    /** Host frame for TX (20 bytes, no timestamp). */
    fun encodeFrame(frame: NativeFrame, echoId: Int, channel: Int = 0): ByteArray {
        require(!frame.isError) { "Error frames cannot be sent" }
        var canId = frame.id
        if (frame.isExtended) canId = canId or CAN_EFF_FLAG
        if (frame.isRtr) canId = canId or CAN_RTR_FLAG
        val b = le(FRAME_SIZE).putInt(echoId).putInt(canId)
        b.put(frame.dlc.toByte()).put(channel.toByte()).put(0).put(0)
        val data = ByteArray(8)
        if (!frame.isRtr) frame.data.copyInto(data, 0, 0, frame.dlc)
        b.put(data)
        return b.array()
    }

    fun decodeFrame(buf: ByteArray, offset: Int, withTimestamp: Boolean): HostFrame {
        val size = if (withTimestamp) FRAME_SIZE_TS else FRAME_SIZE
        require(offset + size <= buf.size) { "host frame truncated" }
        val b = wrap(buf, offset, size)
        val echoId = b.getInt(offset)
        val canId = b.getInt(offset + 4)
        val dlc = buf[offset + 8].toInt() and 0xFF
        val channel = buf[offset + 9].toInt() and 0xFF
        val flags = buf[offset + 10].toInt() and 0xFF
        val data = buf.copyOfRange(offset + 12, offset + 20)
        val ts = if (withTimestamp) b.getInt(offset + 20).toLong() and 0xFFFFFFFFL else null
        return HostFrame(echoId, canId, dlc, channel, flags, data, ts)
    }

    /** Converts a device frame; null for frames that are not valid classic CAN. */
    fun toNative(f: HostFrame, timestampMicros: Long): NativeFrame? {
        val dlc = minOf(f.dlc, 8)
        if (f.canId and CAN_ERR_FLAG != 0) {
            return NativeFrame(id = f.canId and CAN_EFF_MASK, data = f.data, dlc = 8, isError = true, timestampMicros = timestampMicros)
        }
        val ext = f.canId and CAN_EFF_FLAG != 0
        val rtr = f.canId and CAN_RTR_FLAG != 0
        val id = f.canId and (if (ext) CAN_EFF_MASK else CAN_SFF_MASK)
        val data = if (rtr) ByteArray(0) else f.data.copyOf(dlc)
        return NativeFrame(
            id = id, data = data, dlc = dlc, isExtended = ext, isRtr = rtr,
            isTx = f.echoId != ECHO_ID_RX, timestampMicros = timestampMicros,
        )
    }

    /** Bus state carried by a SocketCAN-style error frame, if any. */
    fun stateFromError(frame: NativeFrame): Pair<BusState, ErrorCounters?>? {
        if (!frame.isError) return null
        val counters = if (frame.id and CanErrors.CNT != 0 && frame.data.size >= 8) {
            ErrorCounters(tx = frame.data[6].toInt() and 0xFF, rx = frame.data[7].toInt() and 0xFF)
        } else {
            null
        }
        val crtl = if (frame.data.size > 1) frame.data[1].toInt() and 0xFF else 0
        val state = when {
            frame.id and CanErrors.BUSOFF != 0 -> BusState.BUS_OFF
            frame.id and CanErrors.CRTL == 0 -> return null
            crtl and (CanErrors.CRTL_RX_PASSIVE or CanErrors.CRTL_TX_PASSIVE) != 0 -> BusState.ERROR_PASSIVE
            crtl and (CanErrors.CRTL_RX_WARNING or CanErrors.CRTL_TX_WARNING) != 0 -> BusState.ERROR_WARNING
            crtl and CanErrors.CRTL_ACTIVE != 0 -> BusState.ACTIVE
            else -> return null
        }
        return state to counters
    }

    /** Reassembles fixed-size host frames from USB reads. */
    class FrameAssembler(private val frameSize: Int) {
        private val pending = ByteArray(frameSize)
        private var pendingLength = 0

        fun feed(buf: ByteArray, len: Int, onFrame: (ByteArray, Int) -> Unit) {
            var i = 0
            if (pendingLength > 0) {
                val take = minOf(frameSize - pendingLength, len)
                buf.copyInto(pending, pendingLength, 0, take)
                pendingLength += take
                i = take
                if (pendingLength < frameSize) return
                onFrame(pending, 0)
                pendingLength = 0
            }
            while (len - i >= frameSize) {
                onFrame(buf, i)
                i += frameSize
            }
            if (i < len) {
                buf.copyInto(pending, 0, i, len)
                pendingLength = len - i
            }
        }

        fun reset() {
            pendingLength = 0
        }
    }

    /** Hands out echo IDs for in-flight TX frames and maps echoes back to them. */
    class EchoIdPool(private val size: Int = 10) {
        private val inFlight = arrayOfNulls<NativeFrame>(size)

        @Synchronized
        fun acquire(frame: NativeFrame): Int? {
            for (i in 0 until size) {
                if (inFlight[i] == null) {
                    inFlight[i] = frame
                    return i
                }
            }
            return null
        }

        @Synchronized
        fun release(id: Int): NativeFrame? {
            if (id !in 0 until size) return null
            return inFlight[id].also { inFlight[id] = null }
        }

        @Synchronized
        fun clear() = inFlight.fill(null)

        @Synchronized
        fun inFlightCount(): Int = inFlight.count { it != null }
    }
}

/** Extends a 32-bit microsecond counter (wraps every ~71.6 minutes) to 64 bits. */
class WrappingMicros {
    private var last = -1L
    private var high = 0L

    fun extend(us32: Long): Long {
        val v = us32 and 0xFFFFFFFFL
        if (last >= 0 && v < last && last - v > 0x80000000L) high += 0x100000000L
        last = v
        return high + v
    }
}
