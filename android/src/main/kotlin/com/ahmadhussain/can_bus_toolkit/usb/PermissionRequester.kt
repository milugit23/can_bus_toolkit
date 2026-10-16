package com.ahmadhussain.can_bus_toolkit.usb

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build

/**
 * Requests USB device permission.
 *
 * The PendingIntent wraps an explicit intent (package set) and is FLAG_MUTABLE on
 * API 31+, because the system adds EXTRA_DEVICE / EXTRA_PERMISSION_GRANTED to it and
 * Android 14 forbids mutable implicit PendingIntents. The result is re-checked with
 * [UsbManager.hasPermission] rather than trusting the extra alone.
 */
class PermissionRequester(
    private val context: Context,
    private val usbManager: UsbManager,
    private val onResult: (UsbDevice, Boolean) -> Unit,
) {
    private val action = "${context.packageName}.can_bus_toolkit.USB_PERMISSION"
    private val coordinator = PermissionCoordinator()
    private val devices = HashMap<String, UsbDevice>()
    private var receiverRegistered = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            if (intent.action != action) return
            val device = intent.usbDeviceExtra() ?: synchronized(this@PermissionRequester) {
                coordinator.pendingDevices().singleOrNull()?.let { devices[it] }
            } ?: return
            val granted = usbManager.hasPermission(device) ||
                intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
            finish(device, granted)
        }
    }

    /** Suspends until the user answers. Returns true immediately if permission is already held. */
    suspend fun request(device: UsbDevice): Boolean {
        if (usbManager.hasPermission(device)) return true
        val ticket = synchronized(this) {
            coordinator.begin(device.deviceName).also {
                if (it.isNew) {
                    devices[device.deviceName] = device
                    ensureReceiver()
                }
            }
        }
        if (ticket.isNew) {
            try {
                usbManager.requestPermission(device, pendingIntent(device))
            } catch (e: RuntimeException) {
                finish(device, false)
                throw e
            }
        }
        return ticket.result.await()
    }

    /** Completes a pending request with `false`, for example when the device detaches. */
    fun cancel(device: UsbDevice) = finish(device, false, notify = false)

    /** Cancels all pending requests and unregisters the receiver. */
    @Synchronized
    fun release() {
        coordinator.cancelAll()
        devices.clear()
        unregisterIfIdle()
    }

    private fun finish(device: UsbDevice, granted: Boolean, notify: Boolean = true) {
        val completed = synchronized(this) {
            devices.remove(device.deviceName)
            coordinator.complete(device.deviceName, granted).also { unregisterIfIdle() }
        }
        if (completed && notify) onResult(device, granted)
    }

    private fun ensureReceiver() {
        if (receiverRegistered) return
        context.registerNotExportedReceiver(receiver, IntentFilter(action))
        receiverRegistered = true
    }

    private fun unregisterIfIdle() {
        if (!receiverRegistered || coordinator.hasPending) return
        runCatching { context.unregisterReceiver(receiver) }
        receiverRegistered = false
    }

    private fun pendingIntent(device: UsbDevice): PendingIntent {
        val intent = Intent(action).setPackage(context.packageName)
        val mutability = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        return PendingIntent.getBroadcast(
            context,
            device.deviceId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutability,
        )
    }
}
