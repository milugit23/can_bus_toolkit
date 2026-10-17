package com.ahmadhussain.can_bus_toolkit.fakes

import com.ahmadhussain.can_bus_toolkit.usb.EndpointType
import com.ahmadhussain.can_bus_toolkit.usb.UsbEndpointDescriptor
import com.ahmadhussain.can_bus_toolkit.usb.UsbInterfaceDescriptor
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo
import java.util.concurrent.LinkedBlockingDeque
import java.util.concurrent.TimeUnit

/**
 * Scriptable [UsbIo]. IN transfers are served from per-endpoint queues of chunks
 * (one chunk per USB read, so tests can split packets across reads); OUT transfers
 * and control requests are recorded.
 */
class FakeUsbIo(override val interfaces: List<UsbInterfaceDescriptor> = emptyList()) : UsbIo {

    data class Control(val requestType: Int, val request: Int, val value: Int, val index: Int, val data: ByteArray?)

    val claimed = mutableListOf<Int>()
    val controls = mutableListOf<Control>()
    val written = mutableMapOf<Int, MutableList<ByteArray>>()
    private val inbound = java.util.concurrent.ConcurrentHashMap<Int, LinkedBlockingDeque<ByteArray>>()

    var claimResult = true
    var controlResult: (Control) -> Int = { it.data?.size ?: 0 }
    /** Fills IN control buffers; returns bytes written or a negative error. Null = [controlResult]. */
    var controlHandler: ((Control, ByteArray?) -> Int)? = null
    /** Called after each OUT transfer, for scripting device replies. */
    var onWrite: ((endpoint: Int, bytes: ByteArray) -> Unit)? = null
    /** IN transfers fail immediately, like a detached device. */
    var failInImmediately = false
    /** Max bytes accepted per OUT transfer; -1 to fail. */
    var writeLimit = Int.MAX_VALUE
    @Volatile
    var closeCount = 0
        private set
    val isClosed get() = closeCount > 0

    fun enqueueIn(endpoint: Int, vararg chunks: ByteArray) {
        val q = inbound.getOrPut(endpoint) { LinkedBlockingDeque() }
        chunks.forEach { q.add(it) }
    }

    fun writes(endpoint: Int): List<ByteArray> = synchronized(written) { written[endpoint].orEmpty().toList() }

    fun controlRequests(): List<Control> = synchronized(controls) { controls.toList() }

    override fun claim(interfaceId: Int): Boolean {
        if (claimResult) claimed += interfaceId
        return claimResult
    }

    override fun controlTransfer(
        requestType: Int, request: Int, value: Int, index: Int, buffer: ByteArray?, length: Int, timeoutMs: Int,
    ): Int {
        val c = Control(requestType, request, value, index, buffer?.copyOf(length))
        synchronized(controls) { controls += c }
        return controlHandler?.invoke(c, buffer) ?: controlResult(c)
    }

    override fun bulkTransfer(endpointAddress: Int, buffer: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int {
        if (isClosed) return -1
        if ((endpointAddress and 0x80) != 0) {
            if (failInImmediately) return -1
            val queue = inbound.getOrPut(endpointAddress) { LinkedBlockingDeque() }
            val chunk = queue.poll(timeoutMs.toLong(), TimeUnit.MILLISECONDS) ?: return -1
            val n = minOf(chunk.size, length)
            chunk.copyInto(buffer, offset, 0, n)
            if (n < chunk.size) queue.addFirst(chunk.copyOfRange(n, chunk.size))
            return n
        }
        if (writeLimit < 0) return -1
        val n = minOf(length, writeLimit)
        val bytes = buffer.copyOfRange(offset, offset + n)
        synchronized(written) { written.getOrPut(endpointAddress) { mutableListOf() } += bytes }
        onWrite?.invoke(endpointAddress, bytes)
        return n
    }

    override fun close() {
        closeCount++
    }

    companion object {
        fun bulk(address: Int, maxPacket: Int = 64) = UsbEndpointDescriptor(address, EndpointType.BULK, maxPacket)
        fun interrupt(address: Int) = UsbEndpointDescriptor(address, EndpointType.INTERRUPT, 8)
        fun iface(id: Int, cls: Int, sub: Int = 0, vararg eps: UsbEndpointDescriptor) =
            UsbInterfaceDescriptor(id, cls, sub, 0, eps.toList())
    }
}
