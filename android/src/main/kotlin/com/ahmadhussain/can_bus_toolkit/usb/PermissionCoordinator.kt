package com.ahmadhussain.can_bus_toolkit.usb

import kotlinx.coroutines.CompletableDeferred

/**
 * Tracks pending USB permission requests so concurrent requests for one device share a
 * single system dialog. Pure Kotlin; the Android receiver lives in [PermissionRequester].
 */
class PermissionCoordinator {

    data class Ticket(val result: CompletableDeferred<Boolean>, val isNew: Boolean)

    private val pending = HashMap<String, CompletableDeferred<Boolean>>()

    /** Joins the pending request for [deviceName] or starts one (isNew = caller shows the dialog). */
    @Synchronized
    fun begin(deviceName: String): Ticket {
        pending[deviceName]?.let { return Ticket(it, isNew = false) }
        val deferred = CompletableDeferred<Boolean>()
        pending[deviceName] = deferred
        return Ticket(deferred, isNew = true)
    }

    /** Completes the pending request for [deviceName]. Returns false if none was pending. */
    @Synchronized
    fun complete(deviceName: String, granted: Boolean): Boolean {
        val deferred = pending.remove(deviceName) ?: return false
        deferred.complete(granted)
        return true
    }

    /** Completes every pending request with `false`. */
    @Synchronized
    fun cancelAll() {
        pending.values.forEach { it.complete(false) }
        pending.clear()
    }

    @Synchronized
    fun pendingDevices(): Set<String> = pending.keys.toSet()

    val hasPending: Boolean
        @Synchronized get() = pending.isNotEmpty()
}
