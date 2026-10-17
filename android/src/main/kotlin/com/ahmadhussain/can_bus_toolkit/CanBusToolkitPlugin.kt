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
 * Flutter plugin entry point, one instance per Flutter engine. Registers the Pigeon host
 * API and event streams against the process-wide [ToolkitRuntime]. Each instance owns
 * the buses it opened: on engine detach only those are released, buses of other engines
 * and of background logging stay open.
 */
class CanBusToolkitPlugin : FlutterPlugin {

    private val owner = SessionOwner.Engine()
    private var scope: CoroutineScope? = null
    private var deviceEvents: DeviceEventsHandler? = null
    private var hostApi: UsbHostApiImpl? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val runtime = ToolkitRuntime.init(binding.applicationContext)
        val scope = MainScope().also { scope = it }
        val messenger = binding.binaryMessenger
        val api = UsbHostApiImpl(runtime.devices, ToolkitRuntime.deviceTable, runtime.registry, runtime.logging, owner)
        hostApi = api
        CanUsbHostApi.setUp(messenger, api)
        DeviceEventsStreamHandler.register(messenger, DeviceEventsHandler(scope, runtime.devices.events).also { deviceEvents = it })
        FrameBatchesStreamHandler.register(messenger, FrameBatchesHandler(owner))
        BusStatesStreamHandler.register(messenger, BusStatesHandler(owner))
        StatisticsStreamHandler.register(messenger, StatisticsHandler(owner))
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        hostApi?.disposed = true
        CanUsbHostApi.setUp(binding.binaryMessenger, null)
        deviceEvents?.onCancel(null)
        ToolkitRuntime.Events.clear(owner)
        val registry = ToolkitRuntime.init(binding.applicationContext).registry
        ToolkitRuntime.scope.launch { registry.releaseAll(owner) }
        scope?.cancel()
        scope = null
        deviceEvents = null
        hostApi = null
    }
}
