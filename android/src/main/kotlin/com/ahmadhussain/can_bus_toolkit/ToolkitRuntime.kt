package com.ahmadhussain.can_bus_toolkit

import android.content.Context
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterFactory
import com.ahmadhussain.can_bus_toolkit.logging.BackgroundLogging
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.pipeline.AdapterConnector
import com.ahmadhussain.can_bus_toolkit.pipeline.BusRegistry
import com.ahmadhussain.can_bus_toolkit.pipeline.BusStateEvent
import com.ahmadhussain.can_bus_toolkit.pipeline.BusStatistics
import com.ahmadhussain.can_bus_toolkit.pipeline.FrameBatch
import com.ahmadhussain.can_bus_toolkit.pipeline.SessionListener
import com.ahmadhussain.can_bus_toolkit.usb.DeviceTable
import com.ahmadhussain.can_bus_toolkit.usb.UsbDeviceManager
import android.util.Log
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Process-wide state shared by every Flutter engine and the background logging service:
 * device table, device manager, bus registry and logging. Created once with the
 * application context and kept for the life of the process (one USB attach/detach
 * receiver), so buses survive hot restart and engine detach while logging.
 */
internal object ToolkitRuntime {
    val deviceTable = DeviceTable()
    /** Process-wide work. A failing job is logged (no frame data) and never kills the process. */
    val scope = CoroutineScope(
        SupervisorJob() + Dispatchers.IO + CoroutineExceptionHandler { _, e ->
            Log.w("can_bus_toolkit", "Background task failed: ${e.javaClass.simpleName}")
        },
    )

    /** A sink registered by one engine; only that engine can clear it. */
    class Sink<T>(val owner: Any, val deliver: (T) -> Unit)

    /** Forwards session output to the most recently attached Flutter engine. Main thread. */
    object Events : SessionListener {
        @Volatile var frames: Sink<FrameBatch>? = null
        @Volatile var states: Sink<BusStateEvent>? = null
        @Volatile var statistics: Sink<BusStatistics>? = null

        /** Clears the sinks that [owner] registered, leaving other engines' sinks alone. */
        fun clear(owner: Any) {
            if (frames?.owner === owner) frames = null
            if (states?.owner === owner) states = null
            if (statistics?.owner === owner) statistics = null
        }

        override fun onFrames(batch: FrameBatch) {
            frames?.deliver?.invoke(batch)
        }

        override fun onState(event: BusStateEvent) {
            states?.deliver?.invoke(event)
        }

        override fun onStatistics(stats: BusStatistics) {
            statistics?.deliver?.invoke(stats)
        }
    }

    @Volatile private var components: Components? = null

    class Components(val devices: UsbDeviceManager, val registry: BusRegistry, val logging: BackgroundLogging)

    @Synchronized
    fun init(context: Context): Components {
        components?.let { return it }
        val app = context.applicationContext
        val devices = UsbDeviceManager(app, deviceTable, scope).also { it.start() }
        val connector = AdapterConnector { deviceName, type, sink ->
            val device = devices.find(deviceName)
                ?: throw ToolkitException(ErrorCode.DISCONNECTED, "Device $deviceName is not attached")
            AdapterFactory.create(type, devices.open(deviceName), sink, device.version)
        }
        val registry = BusRegistry(scope, Dispatchers.Main, connector, Events)
        val logging = BackgroundLogging(app, registry, devices, scope)
        scope.launch { devices.events.collect { registry.onDeviceEvent(it) } }
        return Components(devices, registry, logging).also { components = it }
    }

    fun loggingOrNull(): BackgroundLogging? = components?.logging
}
