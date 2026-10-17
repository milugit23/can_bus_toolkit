package com.ahmadhussain.can_bus_toolkit.api

import com.ahmadhussain.can_bus_toolkit.ToolkitRuntime
import com.ahmadhussain.can_bus_toolkit.generated.BusStateEventMsg
import com.ahmadhussain.can_bus_toolkit.generated.BusStatesStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.FrameBatchMsg
import com.ahmadhussain.can_bus_toolkit.generated.FrameBatchesStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.PigeonEventSink
import com.ahmadhussain.can_bus_toolkit.generated.StatisticsMsg
import com.ahmadhussain.can_bus_toolkit.generated.StatisticsStreamHandler

/** Frame batches to Dart. Batches arrive on the main thread; nothing is buffered without a listener. */
internal class FrameBatchesHandler : FrameBatchesStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<FrameBatchMsg>) {
        ToolkitRuntime.Events.frames = { sink.success(it.toMsg()) }
    }

    override fun onCancel(p0: Any?) {
        ToolkitRuntime.Events.frames = null
    }
}

internal class BusStatesHandler : BusStatesStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<BusStateEventMsg>) {
        ToolkitRuntime.Events.states = { sink.success(it.toMsg()) }
    }

    override fun onCancel(p0: Any?) {
        ToolkitRuntime.Events.states = null
    }
}

internal class StatisticsHandler : StatisticsStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<StatisticsMsg>) {
        ToolkitRuntime.Events.statistics = { sink.success(it.toMsg()) }
    }

    override fun onCancel(p0: Any?) {
        ToolkitRuntime.Events.statistics = null
    }
}
