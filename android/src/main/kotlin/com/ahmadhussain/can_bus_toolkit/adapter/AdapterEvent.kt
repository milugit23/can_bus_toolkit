package com.ahmadhussain.can_bus_toolkit.adapter

import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.ErrorCounters
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

sealed class AdapterEvent {
    /** Received frame, adapter error frame, or own frame after it was sent (isTx). */
    data class Frame(val frame: NativeFrame) : AdapterEvent()

    data class State(val state: BusState, val counters: ErrorCounters?) : AdapterEvent()

    /** [fatal] errors mean the adapter stopped (for example the device is gone). */
    data class Error(val error: Throwable, val fatal: Boolean) : AdapterEvent()
}

/** Receives adapter events. Called on the adapter's RX thread; must not block. */
fun interface AdapterEventSink {
    fun onEvent(event: AdapterEvent)
}
