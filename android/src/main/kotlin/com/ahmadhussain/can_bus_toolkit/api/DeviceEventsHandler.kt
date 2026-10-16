package com.ahmadhussain.can_bus_toolkit.api

import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventMsg
import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventsStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.PigeonEventSink
import com.ahmadhussain.can_bus_toolkit.model.DeviceEvent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch

/** Forwards device events to Dart. [scope] must use the main dispatcher (sink requirement). */
internal class DeviceEventsHandler(
    private val scope: CoroutineScope,
    private val events: Flow<DeviceEvent>,
) : DeviceEventsStreamHandler() {

    private var job: Job? = null

    override fun onListen(p0: Any?, sink: PigeonEventSink<DeviceEventMsg>) {
        job?.cancel()
        job = scope.launch { events.collect { sink.success(it.toMsg()) } }
    }

    override fun onCancel(p0: Any?) {
        job?.cancel()
        job = null
    }
}
