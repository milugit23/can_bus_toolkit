package com.ahmadhussain.can_bus_toolkit.logging

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.pipeline.BusRegistry
import com.ahmadhussain.can_bus_toolkit.pipeline.CanBusSession
import com.ahmadhussain.can_bus_toolkit.pipeline.FilterSet
import com.ahmadhussain.can_bus_toolkit.pipeline.NativeFilter
import com.ahmadhussain.can_bus_toolkit.pipeline.SessionOwner
import com.ahmadhussain.can_bus_toolkit.usb.UsbDeviceManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.BufferedWriter
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStreamWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

data class LoggingRequest(
    val deviceName: String,
    val config: NativeConfig,
    val filters: List<NativeFilter>,
    val fileName: String?,
    val notificationTitle: String,
)

data class LoggingStatus(val isRunning: Boolean, val filePath: String?, val framesWritten: Long, val startedAtEpochMs: Long?)

/**
 * Background candump logging. Keeps a bus session open (owner LOGGING) and runs
 * [BackgroundLoggingService] as a foreground service of type connectedDevice.
 *
 * The app must declare the service and the FOREGROUND_SERVICE / FOREGROUND_SERVICE_
 * CONNECTED_DEVICE permissions itself (docs/PLAN.md Q4); [start] fails with CONFIG and
 * the manifest snippet otherwise. Logs go to app-specific storage only.
 */
class BackgroundLogging(
    private val context: Context,
    private val registry: BusRegistry,
    private val devices: UsbDeviceManager,
    private val ioScope: CoroutineScope,
) {
    private class Active(val session: CanBusSession, val logger: FrameLogger, val file: File, val startedAt: Long)

    private val lock = Mutex()
    @Volatile private var active: Active? = null

    @Volatile var notificationTitle: String = "CAN logging"
        private set

    init {
        registry.addTerminationListener { session ->
            // Check under the lock so a newer logging run is never stopped by mistake.
            ioScope.launch { lock.withLock { if (active?.session === session) stopLocked() } }
        }
    }

    /**
     * Internal app storage (`files/can_logs`). Not external app storage: before scoped
     * storage (Android 9 and older) other apps with storage permission could read that,
     * and logs can contain vehicle identifiers.
     */
    fun logDirectory(): File {
        val dir = File(context.filesDir, LOG_DIR)
        dir.mkdirs()
        return dir
    }

    fun status(): LoggingStatus {
        val a = active ?: return LoggingStatus(false, null, 0, null)
        return LoggingStatus(true, a.file.absolutePath, a.logger.framesWritten, a.startedAt)
    }

    suspend fun start(request: LoggingRequest): String = lock.withLock {
        if (active != null) throw ToolkitException(ErrorCode.ALREADY_OPEN, "Background logging is already running")
        checkManifest()
        val device = devices.listDevices().firstOrNull { it.deviceName == request.deviceName }
            ?: throw ToolkitException(ErrorCode.DISCONNECTED, "Device ${request.deviceName} is not attached")
        val filters = FilterSet.of(request.filters)
        val file = File(logDirectory(), sanitizeFileName(request.fileName))
        val session = registry.open(device, request.config, autoReconnect = false, owner = SessionOwner.Logging)
        val logger: FrameLogger
        try {
            val out = BufferedWriter(OutputStreamWriter(FileOutputStream(file, true), Charsets.US_ASCII))
            logger = FrameLogger(CandumpFileWriter(out, session.startEpochMicros), filters, ioScope) {
                // Disk full or another write error: stop instead of logging into the void.
                ioScope.launch { stop() }
            }
        } catch (e: Throwable) {
            session.release(SessionOwner.Logging)
            throw ToolkitException(ErrorCode.IO, "Cannot create log file: ${e.message}", e)
        }
        session.frameTap = logger::offer
        active = Active(session, logger, file, System.currentTimeMillis())
        notificationTitle = request.notificationTitle
        try {
            val intent = Intent(context, BackgroundLoggingService::class.java).setAction(BackgroundLoggingService.ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent) else context.startService(intent)
        } catch (e: Throwable) {
            stopLocked()
            // ForegroundServiceStartNotAllowedException (Android 12+) when the app is in the background.
            throw ToolkitException(ErrorCode.CONFIG, "Cannot start the logging service: ${e.message}", e)
        }
        file.absolutePath
    }

    /**
     * Stops logging and returns the log file path, or null if logging was not running or
     * no frame was written (the empty file is removed).
     */
    suspend fun stop(): String? = lock.withLock { stopLocked() }

    private suspend fun stopLocked(): String? {
        val a = active ?: return null
        active = null
        a.session.frameTap = null
        a.logger.close()
        a.session.release(SessionOwner.Logging)
        BackgroundLoggingService.requestStop()
        return if (discardIfEmpty(a.file, a.logger.framesWritten)) null else a.file.absolutePath
    }

    private fun checkManifest() {
        val pm = context.packageManager
        val component = ComponentName(context, BackgroundLoggingService::class.java)
        val info = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getServiceInfo(component, PackageManager.ComponentInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getServiceInfo(component, 0)
            }
        } catch (_: PackageManager.NameNotFoundException) {
            null
        }
        val typed = info != null && (
            Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
                info.foregroundServiceType and ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE != 0
            )
        val declared = info != null && typed
        val requested = requestedPermissions()
        val missing = REQUIRED_PERMISSIONS.filter { it !in requested }
        if (!declared || missing.isNotEmpty()) {
            throw ToolkitException(
                ErrorCode.CONFIG,
                "Background logging needs this in the app's AndroidManifest.xml:\n$MANIFEST_SNIPPET",
            )
        }
    }

    private fun requestedPermissions(): Set<String> {
        val pm = context.packageManager
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        }
        return info.requestedPermissions?.toSet().orEmpty()
    }

    companion object {
        const val LOG_DIR = "can_logs"

        val REQUIRED_PERMISSIONS = listOf(
            "android.permission.FOREGROUND_SERVICE",
            "android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE",
        )

        val MANIFEST_SNIPPET = """
            <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
            <uses-permission android:name="android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE" />
            <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
            <service
                android:name="com.ahmadhussain.can_bus_toolkit.logging.BackgroundLoggingService"
                android:exported="false"
                android:foregroundServiceType="connectedDevice" />
        """.trimIndent()

        /**
         * Removes [file] if this run wrote no frames and the file is empty. A file that
         * already had content (an appended run with a custom name) is kept. Returns true
         * if the file is gone.
         */
        fun discardIfEmpty(file: File, framesWritten: Long): Boolean {
            if (framesWritten > 0 || !file.exists() || file.length() > 0) return false
            return file.delete()
        }

        /** Keeps [name] inside the log directory: letters, digits, dot, dash, underscore; `.log` suffix. */
        fun sanitizeFileName(name: String?, now: Date = Date()): String {
            val base = name?.trim()
                ?.substringAfterLast('/')?.substringAfterLast('\\')
                ?.trimStart('.')
                ?.takeIf { it.isNotBlank() }
                ?.replace(Regex("[^A-Za-z0-9._-]"), "_")
                ?: "can_" + SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(now)
            return if (base.endsWith(".log")) base else "$base.log"
        }
    }
}
