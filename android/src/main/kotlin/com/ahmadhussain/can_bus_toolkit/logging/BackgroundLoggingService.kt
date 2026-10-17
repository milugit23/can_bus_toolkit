package com.ahmadhussain.can_bus_toolkit.logging

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import com.ahmadhussain.can_bus_toolkit.R
import com.ahmadhussain.can_bus_toolkit.ToolkitRuntime
import kotlinx.coroutines.launch

/**
 * Foreground service (type connectedDevice) that keeps the process alive while
 * [BackgroundLogging] writes a candump log. Shows a persistent notification with the
 * frame count and a stop action. Declared by the app, not the plugin (docs/PLAN.md Q4).
 *
 * The service always calls startForeground first (Android requires it after
 * startForegroundService), then stops itself if logging is no longer running. It is never
 * stopped from outside before onStartCommand ran: [BackgroundLogging] calls [requestStop].
 */
class BackgroundLoggingService : Service() {

    private val handler = Handler(Looper.getMainLooper())
    private val updater = object : Runnable {
        override fun run() {
            val logging = ToolkitRuntime.loggingOrNull()
            if (logging == null || !logging.status().isRunning) {
                stopNow()
                return
            }
            notificationManager().notify(NOTIFICATION_ID, buildNotification())
            handler.postDelayed(this, UPDATE_INTERVAL_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannel()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, buildNotification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(NOTIFICATION_ID, buildNotification())
            }
        } catch (e: Exception) {
            // SecurityException (missing prerequisites) or a manifest without the type.
            ToolkitRuntime.loggingOrNull()?.let { ToolkitRuntime.scope.launch { it.stop() } }
            stopSelf()
            return START_NOT_STICKY
        }
        val logging = ToolkitRuntime.loggingOrNull()
        if (logging == null || intent?.action == ACTION_STOP || !logging.status().isRunning) {
            if (intent?.action == ACTION_STOP) logging?.let { ToolkitRuntime.scope.launch { it.stop() } }
            stopNow()
            return START_NOT_STICKY
        }
        handler.removeCallbacks(updater)
        handler.postDelayed(updater, UPDATE_INTERVAL_MS)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(updater)
        if (instance === this) instance = null
        ToolkitRuntime.loggingOrNull()?.let { logging ->
            if (logging.status().isRunning) ToolkitRuntime.scope.launch { logging.stop() }
        }
        super.onDestroy()
    }

    private fun stopNow() {
        handler.removeCallbacks(updater)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun buildNotification(): Notification {
        val logging = ToolkitRuntime.loggingOrNull()
        val status = logging?.status()
        val text = "${status?.framesWritten ?: 0} frames logged"
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, BackgroundLoggingService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 2, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.can_bus_toolkit_logging)
            .setContentTitle(logging?.notificationTitle ?: "CAN logging")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(CHANNEL_ID, "CAN bus logging", NotificationManager.IMPORTANCE_LOW)
        notificationManager().createNotificationChannel(channel)
    }

    private fun notificationManager() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    companion object {
        const val ACTION_START = "com.ahmadhussain.can_bus_toolkit.action.START_LOGGING"
        const val ACTION_STOP = "com.ahmadhussain.can_bus_toolkit.action.STOP_LOGGING"
        const val CHANNEL_ID = "can_bus_toolkit_logging"
        private const val NOTIFICATION_ID = 0x4341
        private const val UPDATE_INTERVAL_MS = 2000L

        @Volatile private var instance: BackgroundLoggingService? = null

        /**
         * Stops the running service. A service that was started but has not reached
         * onStartCommand yet stops itself there, because logging is no longer running.
         */
        fun requestStop() {
            val service = instance ?: return
            service.handler.post { service.stopNow() }
        }
    }
}
