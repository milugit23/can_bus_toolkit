package com.ahmadhussain.can_bus_toolkit.usb

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Detects USB permission that Android grants shortly after an attach.
 *
 * When the user chose "always open this app" for a device, Android sends
 * ACTION_USB_DEVICE_ATTACHED first and grants permission a few milliseconds later while
 * it starts the default activity. No broadcast reports that grant, so a device that
 * was attached without permission is re-checked on a short schedule and [onGranted] is
 * called once permission appears. Grants from our own permission dialog are reported by
 * [PermissionRequester] instead. Pure Kotlin.
 */
class AttachPermissionWatcher(
    private val scope: CoroutineScope,
    private val hasPermission: (deviceName: String) -> Boolean,
    private val onGranted: (deviceName: String) -> Unit,
    private val delaysMs: List<Long> = DEFAULT_DELAYS_MS,
) {
    private val jobs = HashMap<String, Job>()

    /** Starts re-checking [deviceName]; replaces an earlier watch for the same device. */
    @Synchronized
    fun watch(deviceName: String) {
        jobs.remove(deviceName)?.cancel()
        // Lazy start: the job is registered before it can finish and remove itself.
        lateinit var job: Job
        job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                for (d in delaysMs) {
                    delay(d)
                    if (hasPermission(deviceName)) {
                        forget(deviceName, job)
                        onGranted(deviceName)
                        return@launch
                    }
                }
            } finally {
                forget(deviceName, job)
            }
        }
        jobs[deviceName] = job
        job.start()
    }

    /** Stops watching [deviceName], for example after it was detached. */
    @Synchronized
    fun cancel(deviceName: String) {
        jobs.remove(deviceName)?.cancel()
    }

    @Synchronized
    fun cancelAll() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
    }

    @Synchronized
    fun watching(): Set<String> = jobs.keys.toSet()

    /** Removes [job] only if it is still the current watch for [deviceName]. */
    @Synchronized
    private fun forget(deviceName: String, job: Job) {
        if (jobs[deviceName] === job) jobs.remove(deviceName)
    }

    companion object {
        /** About 9 s in total; the system grant normally lands within the first check. */
        val DEFAULT_DELAYS_MS = listOf(100L, 250L, 500L, 1000L, 2000L, 5000L)
    }
}
