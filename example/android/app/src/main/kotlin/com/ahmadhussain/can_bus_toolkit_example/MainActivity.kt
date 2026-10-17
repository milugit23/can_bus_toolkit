package com.ahmadhussain.can_bus_toolkit_example

import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Requests POST_NOTIFICATIONS (Android 13+) so the background logging notification is
 * visible. Kept here instead of a permission plugin to avoid an extra dependency.
 */
class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "requestNotifications") return@setMethodCallHandler result.notImplemented()
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED
            ) {
                result.success(true)
            } else {
                pending?.success(false)
                pending = result
                requestPermissions(arrayOf(PERMISSION), REQUEST_CODE)
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_CODE) return
        pending?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        pending = null
    }

    companion object {
        private const val CHANNEL = "can_bus_toolkit_example/permissions"
        private const val PERMISSION = "android.permission.POST_NOTIFICATIONS"
        private const val REQUEST_CODE = 0x4E01
    }
}
