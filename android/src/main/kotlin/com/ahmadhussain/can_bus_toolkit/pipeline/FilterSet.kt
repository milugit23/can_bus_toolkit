package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException

data class NativeFilter(val id: Int, val mask: Int, val isExtended: Boolean) {
    fun validate() {
        val max = if (isExtended) 0x1FFFFFFF else 0x7FF
        if (id !in 0..max || mask !in 0..max) throw ToolkitException(ErrorCode.CONFIG, "Filter out of range: $this")
    }

    fun matches(frame: NativeFrame) = frame.isExtended == isExtended && (frame.id and mask) == (id and mask)
}

/**
 * Immutable acceptance filters, OR-combined; empty accepts everything. Same rules as the
 * Dart `CanFilter`: only received data/remote frames are filtered, own (tx) frames and
 * error frames always pass.
 */
class FilterSet private constructor(private val filters: List<NativeFilter>) {
    val isEmpty: Boolean get() = filters.isEmpty()

    fun accepts(frame: NativeFrame): Boolean {
        if (filters.isEmpty() || frame.isTx || frame.isError) return true
        for (f in filters) if (f.matches(frame)) return true
        return false
    }

    companion object {
        val ACCEPT_ALL = FilterSet(emptyList())

        fun of(filters: List<NativeFilter>): FilterSet {
            filters.forEach { it.validate() }
            return if (filters.isEmpty()) ACCEPT_ALL else FilterSet(filters.toList())
        }
    }
}
