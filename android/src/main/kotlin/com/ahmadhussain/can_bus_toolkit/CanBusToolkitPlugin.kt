package com.ahmadhussain.can_bus_toolkit

import com.ahmadhussain.can_bus_toolkit.api.DeviceEventsHandler
import com.ahmadhussain.can_bus_toolkit.api.UsbHostApiImpl
import com.ahmadhussain.can_bus_toolkit.generated.CanUsbHostApi
import com.ahmadhussain.can_bus_toolkit.generated.DeviceEventsStreamHandler
import com.ahmadhussain.can_bus_toolkit.usb.UsbDeviceManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel

/** Flutter plugin entry point. Registers the Pigeon host API and event streams. */
class CanBusToolkitPlugin : FlutterPlugin {

    private var scope: CoroutineScope? = null
    private var devices: UsbDeviceManager? = null
    private var deviceEvents: DeviceEventsHandler? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val scope = MainScope().also { scope = it }
        val devices = UsbDeviceManager(binding.applicationContext, ToolkitRuntime.deviceTable)
            .also { it.start(); devices = it }
        CanUsbHostApi.setUp(binding.binaryMessenger, UsbHostApiImpl(devices, ToolkitRuntime.deviceTable))
        val handler = DeviceEventsHandler(scope, devices.events).also { deviceEvents = it }
        DeviceEventsStreamHandler.register(binding.binaryMessenger, handler)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        CanUsbHostApi.setUp(binding.binaryMessenger, null)
        deviceEvents?.onCancel(null)
        devices?.stop()
        scope?.cancel()
        deviceEvents = null
        devices = null
        scope = null
    }
}
