package online.jjji.flowledger.capture

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService
import java.util.concurrent.atomic.AtomicBoolean

internal enum class CaptureServiceKind(
    val queue: String,
    val requiresConnection: Boolean,
) {
    NOTIFICATION("notify", true),
    SMS("sms", false),
    PAGE("page", true);

    companion object {
        fun fromQueue(queue: String): CaptureServiceKind? =
            entries.firstOrNull { it.queue == queue }
    }
}

/**
 * 本机采集服务的唯一状态与维护入口。
 *
 * 权限、无障碍总开关与通知使用权都从系统设置读取；running 来自服务生命周期
 * 上报的真实连接状态。watcher 只处理采集内容，不再各自读设置或尝试恢复服务。
 */
object CaptureServiceControl {
    const val SMS_PERMISSION_REQUEST = 1001

    private val notificationConnected = AtomicBoolean(false)
    private val pageConnected = AtomicBoolean(false)

    fun status(context: Context, queue: String): Map<String, Any?> {
        val service = CaptureServiceKind.fromQueue(queue)
            ?: return mapOf(
                "running" to false,
                "permissionGranted" to false,
                "pending" to CaptureStore.pendingCount(context, queue),
            )
        val permissionGranted = permissionGranted(context, service)
        return captureServiceStatus(
            service = service,
            permissionGranted = permissionGranted,
            connected = connected(service),
            pending = CaptureStore.pendingCount(context, queue),
        )
    }

    fun permissionGranted(context: Context, queue: String): Boolean {
        val service = CaptureServiceKind.fromQueue(queue) ?: return false
        return permissionGranted(context, service)
    }

    fun requiresRuntimePermission(context: Context, queue: String): Boolean =
        queue == CaptureServiceKind.SMS.queue &&
            !permissionGranted(context, CaptureServiceKind.SMS)

    /** 打开系统授权页；短信运行时权限也由这里发起。 */
    fun requestPermission(context: Context, queue: String): Boolean {
        val service = CaptureServiceKind.fromQueue(queue) ?: return false
        return when (service) {
            CaptureServiceKind.NOTIFICATION -> openNotificationSettings(context)
            CaptureServiceKind.PAGE -> openAccessibilitySettings(context)
            CaptureServiceKind.SMS -> requestSmsPermission(context)
        }
    }

    /**
     * 检查并恢复服务。通知监听可通过系统 API 重绑；无障碍只能打开系统开关，
     * 让用户重新启用；短信权限只核对状态。
     */
    fun maintain(context: Context, queue: String): Boolean {
        val service = CaptureServiceKind.fromQueue(queue) ?: return false
        val permissionGranted = permissionGranted(context, service)
        val connected = connected(service)
        if (!captureServiceNeedsMaintenance(
                service = service,
                permissionGranted = permissionGranted,
                connected = connected,
            )
        ) {
            return when (service) {
                CaptureServiceKind.SMS -> permissionGranted
                else -> permissionGranted && connected
            }
        }
        return when (service) {
            CaptureServiceKind.NOTIFICATION -> requestNotificationRebind(context)
            CaptureServiceKind.PAGE -> openAccessibilitySettings(context)
            CaptureServiceKind.SMS -> permissionGranted
        }
    }

    /** 由两个系统服务在生命周期回调里上报，不能由 watcher 猜测。 */
    internal fun setConnected(service: CaptureServiceKind, connected: Boolean) {
        when (service) {
            CaptureServiceKind.NOTIFICATION -> notificationConnected.set(connected)
            CaptureServiceKind.PAGE -> pageConnected.set(connected)
            CaptureServiceKind.SMS -> Unit
        }
    }

    internal fun isConnected(service: CaptureServiceKind): Boolean = connected(service)

    private fun connected(service: CaptureServiceKind): Boolean = when (service) {
        CaptureServiceKind.NOTIFICATION -> notificationConnected.get()
        CaptureServiceKind.SMS -> false
        CaptureServiceKind.PAGE -> pageConnected.get()
    }

    private fun permissionGranted(
        context: Context,
        service: CaptureServiceKind,
    ): Boolean = when (service) {
        CaptureServiceKind.NOTIFICATION -> notificationPermissionGranted(context)
        CaptureServiceKind.PAGE -> accessibilityPermissionGranted(context)
        CaptureServiceKind.SMS ->
            context.checkSelfPermission(Manifest.permission.RECEIVE_SMS) ==
                PackageManager.PERMISSION_GRANTED
    }

    private fun notificationPermissionGranted(context: Context): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        val expected = ComponentName(context, NotificationCaptureService::class.java)
        return enabled.split(':').any {
            ComponentName.unflattenFromString(it) == expected
        }
    }

    private fun accessibilityPermissionGranted(context: Context): Boolean {
        // 列表里有本服务不等于服务在跑：无障碍总开关关掉时列表仍然保留。
        val masterEnabled = Settings.Secure.getInt(
            context.contentResolver,
            Settings.Secure.ACCESSIBILITY_ENABLED,
            0,
        ) == 1
        if (!masterEnabled) return false
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        val expected = ComponentName(context, PaymentPageCaptureService::class.java)
        return enabled
            .split(':')
            .mapNotNull { ComponentName.unflattenFromString(it) }
            .any { it == expected }
    }

    private fun requestNotificationRebind(context: Context): Boolean {
        return try {
            NotificationListenerService.requestRebind(
                ComponentName(context, NotificationCaptureService::class.java),
            )
            CaptureLog.log(context, "info", "capture.listener_rebind_requested")
            true
        } catch (error: Exception) {
            CaptureLog.log(
                context,
                "warning",
                "capture.listener_rebind_failed",
                mapOf("error" to error.message),
            )
            false
        }
    }

    private fun requestSmsPermission(context: Context): Boolean {
        if (permissionGranted(context, CaptureServiceKind.SMS)) {
            CaptureLog.log(context, "info", "capture.sms_permission_already")
            return true
        }
        CaptureLog.log(context, "info", "capture.sms_permission_requested")
        val activity = context as? Activity ?: return false
        activity.requestPermissions(
            arrayOf(Manifest.permission.RECEIVE_SMS),
            SMS_PERMISSION_REQUEST,
        )
        return true
    }

    private fun openNotificationSettings(context: Context): Boolean {
        val component = ComponentName(
            context,
            NotificationCaptureService::class.java,
        ).flattenToString()
        val candidates = buildList {
            // Android 11+ 可以直接打开本应用的「通知使用权」详情页。
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                add(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                        .putExtra(
                            Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                            component,
                        ),
                )
            }
            add(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            add(Intent(Settings.ACTION_SETTINGS))
        }
        return openFirst(
            context,
            CaptureServiceKind.NOTIFICATION,
            candidates,
        )
    }

    private fun openAccessibilitySettings(context: Context): Boolean =
        openFirst(
            context,
            CaptureServiceKind.PAGE,
            listOf(
                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS),
                Intent(Settings.ACTION_SETTINGS),
            ),
        )

    private fun openFirst(
        context: Context,
        service: CaptureServiceKind,
        candidates: List<Intent>,
    ): Boolean {
        for (candidate in candidates) {
            try {
                context.startActivity(
                    Intent(candidate).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            }
        }
        CaptureLog.log(
            context,
            "warning",
            "capture.service_settings_open_failed",
            mapOf("service" to service.queue),
        )
        return false
    }
}

internal fun captureServiceStatus(
    service: CaptureServiceKind,
    permissionGranted: Boolean,
    connected: Boolean,
    pending: Int,
): Map<String, Any?> {
    val running = when (service) {
        CaptureServiceKind.SMS -> permissionGranted
        else -> permissionGranted && connected
    }
    return mapOf(
        "running" to running,
        "permissionGranted" to permissionGranted,
        "pending" to pending,
    )
}

internal fun captureServiceNeedsMaintenance(
    service: CaptureServiceKind,
    permissionGranted: Boolean,
    connected: Boolean,
): Boolean =
    service.requiresConnection && permissionGranted && !connected
