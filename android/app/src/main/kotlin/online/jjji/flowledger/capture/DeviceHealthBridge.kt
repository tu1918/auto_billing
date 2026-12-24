package online.jjji.flowledger.capture

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 保活状态与系统设置入口。状态只读系统开关与本机记录；
 * 自启动和最近任务锁定没有可查询的系统状态，只记用户点过「已设置」的时间。
 */
object DeviceHealthBridge {
    private const val PREFS = "keepalive"
    private const val AUTO_START_CONFIRMED_AT = "auto_start_confirmed_at"
    private const val RECENT_TASK_LOCKED_CONFIRMED_AT = "recent_task_locked_confirmed_at"
    private const val ISO_PATTERN = "yyyy-MM-dd'T'HH:mm:ss.SSSXXX"

    /** 厂商自启动管理页。入口不存在时 startActivity 会抛异常，继续试下一个。 */
    private val AUTO_START_INTENTS = listOf(
        componentIntent(
            "com.miui.securitycenter",
            "com.miui.permcenter.autostart.AutoStartManagementActivity",
        ),
        componentIntent(
            "com.huawei.systemmanager",
            "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        ),
        componentIntent(
            "com.coloros.safecenter",
            "com.coloros.safecenter.permission.startup.StartupAppListActivity",
        ),
        componentIntent(
            "com.vivo.permissionmanager",
            "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
        ),
        componentIntent(
            "com.samsung.android.lool",
            "com.samsung.android.sm.ui.battery.BatteryActivity",
        ),
        componentIntent(
            "com.meizu.safe",
            "com.meizu.safe.permission.SmartBGActivity",
        ),
    )

    fun health(context: Context): Map<String, Any?> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return mapOf(
            "accessibilityEnabled" to
                CaptureServiceControl.permissionGranted(
                    context,
                    CaptureServiceKind.PAGE.queue,
                ),
            "batteryOptimizationIgnored" to batteryOptimizationIgnored(context),
            "autoStartConfirmedAt" to prefs.getLong(AUTO_START_CONFIRMED_AT, 0L).isoOrNull(),
            "recentTaskLockedConfirmedAt" to
                prefs.getLong(RECENT_TASK_LOCKED_CONFIRMED_AT, 0L).isoOrNull(),
        )
    }

    fun openAccessibilitySettings(context: Context): Boolean =
        CaptureServiceControl.requestPermission(context, CaptureServiceKind.PAGE.queue)

    /** 只打开系统的电池优化列表，不申请 REQUEST_IGNORE_BATTERY_OPTIMIZATIONS。 */
    fun openBatteryOptimizationSettings(context: Context): Boolean =
        openFirst(
            context,
            "battery_optimization",
            listOf(
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                Intent(Settings.ACTION_SETTINGS),
            ),
        )

    /** 直接弹出系统的电池优化豁免框；厂商不支持该入口时退回电池优化列表。 */
    fun requestBatteryOptimizationExemption(context: Context): Boolean {
        if (batteryOptimizationIgnored(context)) return true
        return openFirst(
            context,
            "battery_optimization_request",
            listOf(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.fromParts("package", context.packageName, null)),
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                Intent(Settings.ACTION_SETTINGS),
            ),
        )
    }

    fun openAutoStartSettings(context: Context): Boolean =
        openFirst(
            context,
            "auto_start",
            AUTO_START_INTENTS + appDetailsIntent(context),
        )

    /** 用系统浏览器打开外部链接（设置页悬挂的 App 备案号跳工信部备案系统）。 */
    fun openUrl(context: Context, url: String?): Boolean {
        if (url.isNullOrBlank()) return false
        return openFirst(
            context,
            "external_url",
            listOf(Intent(Intent.ACTION_VIEW, Uri.parse(url))),
        )
    }

    fun confirmAutoStart(context: Context) {
        confirm(context, AUTO_START_CONFIRMED_AT)
    }

    fun confirmRecentTaskLocked(context: Context) {
        confirm(context, RECENT_TASK_LOCKED_CONFIRMED_AT)
    }

    private fun batteryOptimizationIgnored(context: Context): Boolean {
        val power = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            ?: return false
        return power.isIgnoringBatteryOptimizations(context.packageName)
    }

    private fun confirm(context: Context, key: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putLong(key, System.currentTimeMillis())
            .apply()
    }

    /**
     * 按顺序尝试，第一个能打开的就用；全部失败记一条日志并返回 false，不崩。
     * 不用 resolveActivity 预判：Android 11 的包可见性会把它过滤成 null，
     * 把本来能打开的厂商入口误判掉；ActivityNotFoundException 才是准确信号。
     */
    private fun openFirst(
        context: Context,
        target: String,
        candidates: List<Intent>,
    ): Boolean {
        var failure: Exception? = null
        for (candidate in candidates) {
            val intent = Intent(candidate).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
                return true
            } catch (error: ActivityNotFoundException) {
                failure = error
            } catch (error: SecurityException) {
                failure = error
            }
        }
        CaptureLog.log(
            context,
            "warning",
            "keepalive.open_failed",
            mapOf("target" to target, "error" to failure?.message),
        )
        return false
    }

    private fun componentIntent(packageName: String, className: String): Intent =
        Intent().setComponent(ComponentName(packageName, className))

    private fun appDetailsIntent(context: Context): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.fromParts("package", context.packageName, null))

    private fun Long.isoOrNull(): String? {
        if (this <= 0L) return null
        return SimpleDateFormat(ISO_PATTERN, Locale.US).format(Date(this))
    }
}
