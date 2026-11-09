package com.tuxjie.flowledger

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import com.tuxjie.flowledger.capture.CaptureLog
import com.tuxjie.flowledger.capture.CaptureStore
import com.tuxjie.flowledger.capture.NotificationCaptureService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSavePath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "flowledger/capture",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(status(queueOf(call)))
                "drain" -> result.success(CaptureStore.drain(this, queueOf(call)))
                "ack" -> {
                    CaptureStore.ack(this, queueOf(call))
                    result.success(null)
                }
                "requestPermission" -> {
                    requestPermission(queueOf(call))
                    result.success(null)
                }
                "start" -> {
                    CaptureLog.log(
                        this,
                        "info",
                        "capture.start_requested",
                        mapOf("queue" to queueOf(call)),
                    )
                    result.success(null)
                }
                "stop" -> {
                    CaptureLog.log(
                        this,
                        "info",
                        "capture.stop_requested",
                        mapOf("queue" to queueOf(call)),
                    )
                    result.success(null)
                }
                "saveFile" -> saveFile(call.argument<String>("path"), result)
                else -> result.notImplemented()
            }
        }
    }

    private fun queueOf(call: MethodCall): String {
        val queue = call.argument<String>("queue") ?: DEFAULT_QUEUE
        return if (queue in QUEUES) queue else DEFAULT_QUEUE
    }

    private fun status(queue: String): Map<String, Any?> {
        val permissionGranted = when (queue) {
            "notify" -> notificationAccessEnabled()
            "sms" -> smsPermissionGranted()
            else -> false
        }
        return mapOf(
            "running" to permissionGranted,
            "permissionGranted" to permissionGranted,
            "pending" to CaptureStore.pendingCount(this, queue),
        )
    }

    private fun requestPermission(queue: String) {
        when (queue) {
            "notify" -> openNotificationSettings()
            "sms" -> requestSmsPermission()
            "page" -> openAccessibilitySettings()
        }
    }

    private fun smsPermissionGranted(): Boolean =
        checkSelfPermission(Manifest.permission.RECEIVE_SMS) ==
            PackageManager.PERMISSION_GRANTED

    private fun notificationAccessEnabled(): Boolean {
        val enabled = Settings.Secure.getString(
            contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        val expected = ComponentName(this, NotificationCaptureService::class.java)
        return enabled.split(':').any {
            ComponentName.unflattenFromString(it) == expected
        }
    }

    private fun openNotificationSettings() {
        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(intent)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.open_notification_settings_failed",
                mapOf("error" to error.message),
            )
            try {
                startActivity(
                    Intent(Settings.ACTION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            } catch (_: Exception) {
            }
        }
    }

    private fun openAccessibilitySettings() {
        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(intent)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.open_accessibility_settings_failed",
                mapOf("error" to error.message),
            )
        }
    }

    private fun requestSmsPermission() {
        if (smsPermissionGranted()) {
            CaptureLog.log(this, "info", "capture.sms_permission_already")
            return
        }
        CaptureLog.log(this, "info", "capture.sms_permission_requested")
        requestPermissions(
            arrayOf(Manifest.permission.RECEIVE_SMS),
            SMS_PERMISSION_REQUEST,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != SMS_PERMISSION_REQUEST) return
        val granted =
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
        CaptureLog.log(
            this,
            "info",
            "capture.sms_permission_result",
            mapOf("granted" to granted),
        )
    }

    private fun saveFile(path: String?, result: MethodChannel.Result) {
        if (path == null) {
            result.error("bad_args", "缺少文件路径", null)
            return
        }
        val source = File(path)
        val root = filesDir.canonicalPath + File.separator
        if (!source.exists() || !source.canonicalPath.startsWith(root)) {
            result.error("bad_path", "只能导出应用私有目录里的文件", null)
            return
        }
        if (pendingSaveResult != null) {
            result.error("busy", "已有导出操作在进行", null)
            return
        }

        pendingSaveResult = result
        pendingSavePath = source.absolutePath
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, source.name)
        }
        try {
            startActivityForResult(intent, SAVE_FILE_REQUEST)
        } catch (error: Exception) {
            pendingSaveResult = null
            pendingSavePath = null
            result.error("save_failed", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_FILE_REQUEST) return

        val result = pendingSaveResult ?: return
        val sourcePath = pendingSavePath
        pendingSaveResult = null
        pendingSavePath = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || sourcePath == null) {
            result.success(false)
            return
        }

        try {
            val bytes = File(sourcePath).readBytes()
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("无法打开目标文件")
            CaptureLog.log(
                this,
                "info",
                "capture.diagnostics_saved",
                mapOf("bytes" to bytes.size),
            )
            result.success(true)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.diagnostics_save_failed",
                mapOf("error" to error.message),
            )
            result.error("save_failed", error.message, null)
        }
    }

    private companion object {
        const val SMS_PERMISSION_REQUEST = 1001
        const val SAVE_FILE_REQUEST = 1002
        const val DEFAULT_QUEUE = "notify"
        val QUEUES = setOf("notify", "sms", "page")
    }
}
