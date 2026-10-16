package com.ahmadhussain.can_bus_toolkit.usb

import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import java.util.concurrent.ConcurrentHashMap

/**
 * Maps USB VID/PID pairs to adapter types. Starts with [DEFAULTS]; apps add clone
 * adapters at runtime. Registrations live for the process and are not persisted.
 * Thread-safe.
 */
class DeviceTable(defaults: List<Entry> = DEFAULTS) {

    data class Entry(val vendorId: Int, val productId: Int, val type: AdapterType, val name: String)

    private val entries = ConcurrentHashMap<Int, Entry>()

    init {
        defaults.forEach { put(it) }
    }

    /** Adds or replaces the entry for the entry's VID/PID. */
    fun register(vendorId: Int, productId: Int, type: AdapterType, name: String) {
        if (vendorId !in 0..0xFFFF || productId !in 0..0xFFFF) {
            throw ToolkitException(ErrorCode.CONFIG, "VID/PID must be in 0x0000-0xFFFF")
        }
        if (name.isBlank()) throw ToolkitException(ErrorCode.CONFIG, "Device name must not be blank")
        put(Entry(vendorId, productId, type, name))
    }

    fun lookup(vendorId: Int, productId: Int): Entry? = entries[key(vendorId, productId)]

    fun all(): List<Entry> = entries.values.sortedWith(compareBy({ it.vendorId }, { it.productId }))

    private fun put(entry: Entry) {
        entries[key(entry.vendorId, entry.productId)] = entry
    }

    private fun key(vendorId: Int, productId: Int) = (vendorId shl 16) or productId

    companion object {
        /** Default adapters. Only PCAN-USB 0C72:000C is confirmed against the reference app. */
        val DEFAULTS = listOf(
            Entry(0x0C72, 0x000C, AdapterType.PCAN_USB, "PEAK PCAN-USB"),
            Entry(0x16D0, 0x117E, AdapterType.SLCAN, "CANable (SLCAN)"),
            Entry(0x0483, 0x5740, AdapterType.SLCAN, "STM32 Virtual COM Port (SLCAN)"),
            Entry(0x1D50, 0x606F, AdapterType.GS_USB, "candleLight (gs_usb)"),
        )
    }
}
