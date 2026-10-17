package com.ahmadhussain.can_bus_toolkit.api

import com.ahmadhussain.can_bus_toolkit.ToolkitRuntime
import com.ahmadhussain.can_bus_toolkit.generated.BusStateEventMsg
import com.ahmadhussain.can_bus_toolkit.generated.BusStatesStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.FrameBatchMsg
import com.ahmadhussain.can_bus_toolkit.generated.FrameBatchesStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.PigeonEventSink
import com.ahmadhussain.can_bus_toolkit.generated.StatisticsMsg
import com.ahmadhussain.can_bus_toolkit.generated.StatisticsStreamHandler

/**
 * Event streams to Dart. Sinks are tagged with the engine [owner] so that one engine
 * cancelling or detaching does not silence another. Delivery happens on the main thread;
 * nothing is buffered without a listener.
 */
internal class FrameBatchesHandler(private val owner: Any) : FrameBatchesStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<FrameBatchMsg>) {
        ToolkitRuntime.Events.frames = ToolkitRuntime.Sink(owner) { sink.success(it.toMsg()) }
    }

    override fun onCancel(p0: Any?) {
        if (ToolkitRuntime.Events.frames?.owner === owner) ToolkitRuntime.Events.frames = null
    }
}

internal class BusStatesHandler(private val owner: Any) : BusStatesStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<BusStateEventMsg>) {
        ToolkitRuntime.Events.states = ToolkitRuntime.Sink(owner) { sink.success(it.toMsg()) }
    }

    override fun onCancel(p0: Any?) {
        if (ToolkitRuntime.Events.states?.owner === owner) ToolkitRuntime.Events.states = null
    }
}

internal class StatisticsHandler(private val owner: Any) : StatisticsStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<StatisticsMsg>) {
        ToolkitRuntime.Events.statistics = ToolkitRuntime.Sink(owner) { sink.success(it.toMsg()) }
    }

    override fun onCancel(p0: Any?) {
        if (ToolkitRuntime.Events.statistics?.owner === owner) ToolkitRuntime.Events.statistics = null
    }
}
