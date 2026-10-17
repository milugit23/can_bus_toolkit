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
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Forwards session output to the currently attached Flutter engine, if any. Main thread. */
    object Events : SessionListener {
        @Volatile var frames: ((FrameBatch) -> Unit)? = null
        @Volatile var states: ((BusStateEvent) -> Unit)? = null
        @Volatile var statistics: ((BusStatistics) -> Unit)? = null

        override fun onFrames(batch: FrameBatch) {
            frames?.invoke(batch)
        }

        override fun onState(event: BusStateEvent) {
            states?.invoke(event)
        }

        override fun onStatistics(stats: BusStatistics) {
            statistics?.invoke(stats)
        }
    }

    @Volatile private var components: Components? = null

    class Components(val devices: UsbDeviceManager, val registry: BusRegistry, val logging: BackgroundLogging)

    @Synchronized
    fun init(context: Context): Components {
        components?.let { return it }
        val app = context.applicationContext
        val devices = UsbDeviceManager(app, deviceTable).also { it.start() }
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
