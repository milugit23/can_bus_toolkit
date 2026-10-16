package com.ahmadhussain.can_bus_toolkit.usb

import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException

/** Interfaces and endpoints of a CDC-ACM function. */
data class CdcAcmLayout(
    val controlInterface: Int,
    val dataInterface: Int,
    val bulkIn: Int,
    val bulkOut: Int,
    val maxPacketSize: Int,
)

/**
 * CDC-ACM serial port implemented directly on [UsbIo] (no usb-serial-for-android).
 *
 * Supports the standard two-interface layout (communication class 0x02 / ACM subclass
 * 0x02 plus data class 0x0A, often grouped by an IAD) and single-interface devices that
 * expose bulk IN/OUT on the same interface as the control requests.
 *
 * Not thread-safe for concurrent writes; callers serialise writes.
 */
class CdcAcmPort private constructor(
    private val io: UsbIo,
    val layout: CdcAcmLayout,
) : AutoCloseable {

    /** Sends SET_LINE_CODING. CANable-style adapters ignore the rate but some clones need it. */
    fun setLineCoding(baudRate: Int, dataBits: Int = 8, stopBits: StopBits = StopBits.ONE, parity: Parity = Parity.NONE) {
        val coding = lineCoding(baudRate, dataBits, stopBits, parity)
        val n = io.controlTransfer(
            REQUEST_TYPE_CLASS_INTERFACE_OUT, SET_LINE_CODING, 0, layout.controlInterface,
            coding, coding.size, CONTROL_TIMEOUT_MS,
        )
        if (n < 0) throw ToolkitException(ErrorCode.IO, "SET_LINE_CODING failed ($n)")
    }

    /** Sends SET_CONTROL_LINE_STATE. Not called by default (the reference app never set DTR/RTS). */
    fun setControlLines(dtr: Boolean, rts: Boolean) {
        val value = (if (dtr) 0x01 else 0) or (if (rts) 0x02 else 0)
        val n = io.controlTransfer(
            REQUEST_TYPE_CLASS_INTERFACE_OUT, SET_CONTROL_LINE_STATE, value, layout.controlInterface,
            null, 0, CONTROL_TIMEOUT_MS,
        )
        if (n < 0) throw ToolkitException(ErrorCode.IO, "SET_CONTROL_LINE_STATE failed ($n)")
    }

    /** Writes all of [data]. Throws IO if the device stops accepting bytes. */
    fun write(data: ByteArray, timeoutMs: Int = WRITE_TIMEOUT_MS) {
        var offset = 0
        while (offset < data.size) {
            val chunk = minOf(data.size - offset, MAX_TRANSFER)
            val n = io.bulkTransfer(layout.bulkOut, data, offset, chunk, timeoutMs)
            if (n <= 0) throw ToolkitException(ErrorCode.IO, "CDC write failed after $offset/${data.size} bytes ($n)")
            offset += n
        }
    }

    /**
     * Reads up to [buffer].size bytes. Returns the byte count, or a negative value on
     * timeout or error. `UsbDeviceConnection` reports both the same way, so callers
     * combine this with detach events.
     */
    fun read(buffer: ByteArray, timeoutMs: Int): Int =
        io.bulkTransfer(layout.bulkIn, buffer, 0, buffer.size, timeoutMs)

    override fun close() = io.close()

    enum class StopBits(val code: Int) { ONE(0), ONE_AND_HALF(1), TWO(2) }

    enum class Parity(val code: Int) { NONE(0), ODD(1), EVEN(2), MARK(3), SPACE(4) }

    companion object {
        const val REQUEST_TYPE_CLASS_INTERFACE_OUT = 0x21
        const val SET_LINE_CODING = 0x20
        const val SET_CONTROL_LINE_STATE = 0x22
        const val CDC_COMMUNICATION_CLASS = 0x02
        const val CDC_ACM_SUBCLASS = 0x02
        const val CDC_DATA_CLASS = 0x0A
        const val DEFAULT_BAUD_RATE = 115200
        private const val CONTROL_TIMEOUT_MS = 1000
        private const val WRITE_TIMEOUT_MS = 500
        private const val MAX_TRANSFER = 16384

        /**
         * Finds the CDC-ACM layout, claims its interfaces and sets 115200 8N1 like the
         * reference app. Throws [ToolkitException] (UNSUPPORTED/IO) on failure; the
         * connection is closed in that case.
         */
        fun open(io: UsbIo, baudRate: Int = DEFAULT_BAUD_RATE): CdcAcmPort {
            try {
                val layout = findLayout(io.interfaces)
                    ?: throw ToolkitException(ErrorCode.UNSUPPORTED, "No CDC-ACM interface with bulk IN/OUT found")
                for (id in setOf(layout.controlInterface, layout.dataInterface)) {
                    if (!io.claim(id)) throw ToolkitException(ErrorCode.IO, "claimInterface($id) failed")
                }
                return CdcAcmPort(io, layout).apply { setLineCoding(baudRate) }
            } catch (e: Throwable) {
                io.close()
                throw e
            }
        }

        fun findLayout(interfaces: List<UsbInterfaceDescriptor>): CdcAcmLayout? {
            val data = interfaces.firstOrNull { it.interfaceClass == CDC_DATA_CLASS && it.hasBulkPair() }
            if (data != null) {
                val comms = interfaces.filter {
                    it.interfaceClass == CDC_COMMUNICATION_CLASS && it.interfaceSubclass == CDC_ACM_SUBCLASS
                }
                val control = comms.lastOrNull { it.id < data.id } ?: comms.firstOrNull() ?: data
                return layoutOf(control.id, data)
            }
            val single = interfaces.firstOrNull { it.hasBulkPair() } ?: return null
            return layoutOf(single.id, single)
        }

        /** Seven-byte line coding structure (CDC PSTN 6.3.11), little-endian rate. */
        fun lineCoding(baudRate: Int, dataBits: Int, stopBits: StopBits, parity: Parity): ByteArray {
            require(baudRate > 0) { "baudRate must be positive" }
            require(dataBits in setOf(5, 6, 7, 8, 16)) { "Unsupported data bits: $dataBits" }
            return byteArrayOf(
                (baudRate and 0xFF).toByte(),
                ((baudRate shr 8) and 0xFF).toByte(),
                ((baudRate shr 16) and 0xFF).toByte(),
                ((baudRate shr 24) and 0xFF).toByte(),
                stopBits.code.toByte(),
                parity.code.toByte(),
                dataBits.toByte(),
            )
        }

        private fun UsbInterfaceDescriptor.hasBulkPair() =
            endpoints.any { it.type == EndpointType.BULK && it.isIn } &&
                endpoints.any { it.type == EndpointType.BULK && !it.isIn }

        private fun layoutOf(controlId: Int, data: UsbInterfaceDescriptor): CdcAcmLayout {
            val bulkIn = data.endpoints.first { it.type == EndpointType.BULK && it.isIn }
            val bulkOut = data.endpoints.first { it.type == EndpointType.BULK && !it.isIn }
            return CdcAcmLayout(controlId, data.id, bulkIn.address, bulkOut.address, bulkIn.maxPacketSize)
        }
    }
}
