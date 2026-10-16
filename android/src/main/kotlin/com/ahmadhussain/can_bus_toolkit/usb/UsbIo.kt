package com.ahmadhussain.can_bus_toolkit.usb

import java.io.Closeable

/** USB endpoint transfer type, as in the endpoint descriptor's bmAttributes. */
enum class EndpointType { CONTROL, ISOCHRONOUS, BULK, INTERRUPT }

data class UsbEndpointDescriptor(val address: Int, val type: EndpointType, val maxPacketSize: Int) {
    val isIn: Boolean get() = (address and 0x80) != 0
}

data class UsbInterfaceDescriptor(
    val id: Int,
    val interfaceClass: Int,
    val interfaceSubclass: Int,
    val interfaceProtocol: Int,
    val endpoints: List<UsbEndpointDescriptor>,
)

/**
 * Minimal view of an open USB device. Adapters and [CdcAcmPort] depend on this
 * instead of `UsbDeviceConnection`, so protocol code runs in JVM unit tests.
 *
 * Transfer methods block the calling thread and must not be called on the main thread.
 * Return values follow `UsbDeviceConnection`: bytes transferred, or a negative value
 * on timeout or error.
 */
interface UsbIo : Closeable {
    val interfaces: List<UsbInterfaceDescriptor>

    /** Claims [interfaceId], detaching a kernel driver if needed. Returns false on failure. */
    fun claim(interfaceId: Int): Boolean

    fun controlTransfer(
        requestType: Int,
        request: Int,
        value: Int,
        index: Int,
        buffer: ByteArray?,
        length: Int,
        timeoutMs: Int,
    ): Int

    fun bulkTransfer(endpointAddress: Int, buffer: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int

    /** Releases claimed interfaces and closes the connection. Idempotent. */
    override fun close()
}
