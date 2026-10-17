package com.ahmadhussain.can_bus_toolkit

import com.ahmadhussain.can_bus_toolkit.api.BusStatesHandler
import com.ahmadhussain.can_bus_toolkit.api.DeviceEventsHandler
import com.ahmadhussain.can_bus_toolkit.api.FrameBatchesHandler
import com.ahmadhussain.can_bus_toolkit.api.StatisticsHandler
import com.ahmadhussain.can_bus_toolkit.api.UsbHostApiImpl
import com.ahmadhussain.can_bus_toolkit.generated.BusStatesStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.CanUsbHostApi
import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventsStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.FrameBatchesStreamHandler
import com.ahmadhussain.can_bus_toolkit.generated.StatisticsStreamHandler
import com.ahmadhussain.can_bus_toolkit.pipeline.SessionOwner
import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Flutter plugin entry point. Registers the Pigeon host API and event streams against the
 * process-wide [ToolkitRuntime]. On engine detach, buses opened from Dart are closed;
 * buses kept by background logging stay open.
 */
class CanBusToolkitPlugin : FlutterPlugin {

    private var scope: CoroutineScope? = null
    private var deviceEvents: DeviceEventsHandler? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val runtime = ToolkitRuntime.init(binding.applicationContext)
        val scope = MainScope().also { scope = it }
        val messenger = binding.binaryMessenger
        CanUsbHostApi.setUp(
            messenger,
            UsbHostApiImpl(runtime.devices, ToolkitRuntime.deviceTable, runtime.registry, runtime.logging),
        )
        DeviceEventsStreamHandler.register(messenger, DeviceEventsHandler(scope, runtime.devices.events).also { deviceEvents = it })
        FrameBatchesStreamHandler.register(messenger, FrameBatchesHandler())
        BusStatesStreamHandler.register(messenger, BusStatesHandler())
        StatisticsStreamHandler.register(messenger, StatisticsHandler())
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        CanUsbHostApi.setUp(binding.binaryMessenger, null)
        deviceEvents?.onCancel(null)
        ToolkitRuntime.Events.frames = null
        ToolkitRuntime.Events.states = null
        ToolkitRuntime.Events.statistics = null
        ToolkitRuntime.init(binding.applicationContext).registry.let { registry ->
            ToolkitRuntime.scope.launch { registry.releaseAll(SessionOwner.DART) }
        }
        scope?.cancel()
        scope = null
        deviceEvents = null
    }
}
