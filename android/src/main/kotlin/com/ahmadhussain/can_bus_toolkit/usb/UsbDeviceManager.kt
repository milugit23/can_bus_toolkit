package com.ahmadhussain.can_bus_toolkit.usb

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import com.ahmadhussain.can_bus_toolkit.model.DeviceEvent
import com.ahmadhussain.can_bus_toolkit.model.DeviceEventType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.model.UsbDeviceInfo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow

/**
 * Lists supported adapters, handles permission requests and reports attach/detach.
 *
 * Only devices present in [table] are reported. Detach events are matched by
 * `deviceName`, so unplugging an unrelated USB device never affects an open bus.
 */
class UsbDeviceManager(context: Context, private val table: DeviceTable, scope: CoroutineScope) {

    private val appContext = context.applicationContext
    private val usbManager = appContext.getSystemService(Context.USB_SERVICE) as UsbManager
    private val _events = MutableSharedFlow<DeviceEvent>(
        extraBufferCapacity = 64,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    private var started = false

    /** Attach, detach and permission results for supported devices. Hot flow, no replay. */
    val events: SharedFlow<DeviceEvent> = _events.asSharedFlow()

    private val permissions = PermissionRequester(appContext, usbManager) { device, granted ->
        info(device)?.let {
            val type = if (granted) DeviceEventType.PERMISSION_GRANTED else DeviceEventType.PERMISSION_DENIED
            _events.tryEmit(DeviceEvent(type, it.copy(hasPermission = granted)))
        }
    }

    // Permission granted by the system right after attach ("always open" default) has no
    // broadcast; report it as PERMISSION_GRANTED so waiting sessions reconnect.
    private val attachPermissions = AttachPermissionWatcher(
        scope,
        hasPermission = ::hasPermission,
        onGranted = { name ->
            find(name)?.let(::info)?.let { _events.tryEmit(DeviceEvent(DeviceEventType.PERMISSION_GRANTED, it)) }
        },
    )

    private val attachReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            val device = intent.usbDeviceExtra() ?: return
            when (intent.action) {
                UsbManager.ACTION_USB_DEVICE_ATTACHED ->
                    info(device)?.let {
                        _events.tryEmit(DeviceEvent(DeviceEventType.ATTACHED, it))
                        if (!it.hasPermission) attachPermissions.watch(it.deviceName)
                    }
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    attachPermissions.cancel(device.deviceName)
                    permissions.cancel(device)
                    info(device, detached = true)?.let { _events.tryEmit(DeviceEvent(DeviceEventType.DETACHED, it)) }
                }
            }
        }
    }

    /** Registers the attach/detach receiver. Idempotent. */
    @Synchronized
    fun start() {
        if (started) return
        val filter = IntentFilter().apply {
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        appContext.registerNotExportedReceiver(attachReceiver, filter)
        started = true
    }

    /** Unregisters receivers and cancels pending permission requests. Idempotent. */
    @Synchronized
    fun stop() {
        attachPermissions.cancelAll()
        permissions.release()
        if (!started) return
        runCatching { appContext.unregisterReceiver(attachReceiver) }
        started = false
    }

    fun listDevices(): List<UsbDeviceInfo> =
        usbManager.deviceList.values.mapNotNull { info(it) }.sortedBy { it.deviceName }

    /** The attached [UsbDevice] for [deviceName], or null if it is gone. */
    fun find(deviceName: String): UsbDevice? = usbManager.deviceList[deviceName]

    fun hasPermission(deviceName: String): Boolean =
        find(deviceName)?.let(usbManager::hasPermission) ?: false

    /** Shows the system dialog if needed. Throws DISCONNECTED if the device is not attached. */
    suspend fun requestPermission(deviceName: String): Boolean {
        val device = find(deviceName)
            ?: throw ToolkitException(ErrorCode.DISCONNECTED, "Device $deviceName is not attached")
        return permissions.request(device)
    }

    /** Opens a connection. Throws PERMISSION_DENIED, DISCONNECTED or IO. */
    fun open(deviceName: String): AndroidUsbIo {
        val device = find(deviceName)
            ?: throw ToolkitException(ErrorCode.DISCONNECTED, "Device $deviceName is not attached")
        return AndroidUsbIo.open(usbManager, device)
    }

    fun info(device: UsbDevice, detached: Boolean = false): UsbDeviceInfo? {
        val entry = table.lookup(device.vendorId, device.productId) ?: return null
        val permitted = !detached && usbManager.hasPermission(device)
        return UsbDeviceInfo(
            deviceName = device.deviceName,
            vendorId = device.vendorId,
            productId = device.productId,
            manufacturerName = runCatching { device.manufacturerName }.getOrNull(),
            productName = runCatching { device.productName }.getOrNull(),
            // Needs permission on API 29+; SecurityException otherwise.
            serialNumber = if (permitted) runCatching { device.serialNumber }.getOrNull() else null,
            adapterType = entry.type,
            displayName = entry.name,
            hasPermission = permitted,
        )
    }
}
