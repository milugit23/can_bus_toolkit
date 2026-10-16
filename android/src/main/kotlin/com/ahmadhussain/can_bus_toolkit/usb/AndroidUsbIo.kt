package com.ahmadhussain.can_bus_toolkit.usb

import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/** [UsbIo] backed by `UsbDeviceConnection`. */
class AndroidUsbIo private constructor(
    device: UsbDevice,
    private val connection: UsbDeviceConnection,
) : UsbIo {

    private val androidInterfaces: List<UsbInterface> =
        (0 until device.interfaceCount).map { device.getInterface(it) }
    private val claimed = ConcurrentHashMap<Int, UsbInterface>()
    private val endpoints = ConcurrentHashMap<Int, UsbEndpoint>()
    private val closed = AtomicBoolean(false)

    override val interfaces: List<UsbInterfaceDescriptor> = androidInterfaces.map { it.toDescriptor() }

    override fun claim(interfaceId: Int): Boolean {
        val iface = androidInterfaces.firstOrNull { it.id == interfaceId } ?: return false
        if (claimed.containsKey(interfaceId)) return true
        if (!connection.claimInterface(iface, true)) return false
        claimed[interfaceId] = iface
        for (i in 0 until iface.endpointCount) {
            val ep = iface.getEndpoint(i)
            endpoints[ep.address] = ep
        }
        return true
    }

    override fun controlTransfer(
        requestType: Int,
        request: Int,
        value: Int,
        index: Int,
        buffer: ByteArray?,
        length: Int,
        timeoutMs: Int,
    ): Int {
        if (closed.get()) return -1
        return connection.controlTransfer(requestType, request, value, index, buffer, length, timeoutMs)
    }

    override fun bulkTransfer(endpointAddress: Int, buffer: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int {
        if (closed.get()) return -1
        val ep = endpoints[endpointAddress]
            ?: throw ToolkitException(ErrorCode.IO, "Endpoint 0x%02X not claimed".format(endpointAddress))
        return connection.bulkTransfer(ep, buffer, offset, length, timeoutMs)
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        claimed.values.forEach { runCatching { connection.releaseInterface(it) } }
        claimed.clear()
        endpoints.clear()
        runCatching { connection.close() }
    }

    companion object {
        /**
         * Opens [device]. Throws [ToolkitException] with PERMISSION_DENIED when the app has
         * no permission and IO when the system refuses to open it.
         */
        fun open(usbManager: UsbManager, device: UsbDevice): AndroidUsbIo {
            if (!usbManager.hasPermission(device)) {
                throw ToolkitException(ErrorCode.PERMISSION_DENIED, "No USB permission for ${device.deviceName}")
            }
            val connection = usbManager.openDevice(device)
                ?: throw ToolkitException(ErrorCode.IO, "openDevice returned null for ${device.deviceName}")
            return AndroidUsbIo(device, connection)
        }

        private fun UsbInterface.toDescriptor() = UsbInterfaceDescriptor(
            id = id,
            interfaceClass = interfaceClass,
            interfaceSubclass = interfaceSubclass,
            interfaceProtocol = interfaceProtocol,
            endpoints = (0 until endpointCount).map { i ->
                val ep = getEndpoint(i)
                UsbEndpointDescriptor(ep.address, ep.type.toEndpointType(), ep.maxPacketSize)
            },
        )

        private fun Int.toEndpointType() = when (this) {
            UsbConstants.USB_ENDPOINT_XFER_CONTROL -> EndpointType.CONTROL
            UsbConstants.USB_ENDPOINT_XFER_ISOC -> EndpointType.ISOCHRONOUS
            UsbConstants.USB_ENDPOINT_XFER_BULK -> EndpointType.BULK
            else -> EndpointType.INTERRUPT
        }
    }
}
