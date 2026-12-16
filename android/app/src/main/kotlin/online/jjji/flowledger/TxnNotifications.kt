package online.jjji.flowledger

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/**
 * 识别到新的流水记录时的系统通知。
 *
 * 只报条数，不带金额、商户与账户；锁屏上按 PRIVATE 隐藏正文。
 */
object TxnNotifications {
    private const val CHANNEL_ID = "new_txns"
    private const val TRANSFER_CHANNEL_ID = "wechat_transfer"
    private const val ACCOUNT_CHANNEL_ID = "account_confirm"
    private const val PASSWORD_CHANNEL_ID = "bill_password"
    private const val CAPTURE_MISSED_CHANNEL_ID = "capture_missed"
    private const val NOTIFICATION_ID = 2001
    private const val TRANSFER_NOTIFICATION_ID = 2002
    private const val ACCOUNT_NOTIFICATION_ID = 2003
    private const val PASSWORD_NOTIFICATION_ID = 2004
    private const val CAPTURE_MISSED_NOTIFICATION_ID = 2005

    /** 通知点开时要打开的流水 id。 */
    const val EXTRA_OPEN_TXN = "flowledger.open_txn_id"

    fun status(context: Context): Map<String, Any?> = mapOf(
        "supported" to true,
        "granted" to granted(context),
    )

    fun granted(context: Context): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun notify(context: Context, count: Int, txnId: String? = null): Boolean {
        if (count <= 0 || !granted(context)) return false
        ensureChannel(
            context,
            CHANNEL_ID,
            "新流水通知",
            "识别到新的流水记录时提醒",
        )

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!txnId.isNullOrBlank()) putExtra(EXTRA_OPEN_TXN, txnId)
        }
        val pending = PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val text = "识别到 $count 笔新流水"
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ledger)
            .setContentTitle("寄己记")
            .setContentText(text)
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        return try {
            NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    /** 识别到流水但支出账户未确定，提醒用户补账户。 */
    fun notifyAccountConfirmation(
        context: Context,
        count: Int,
        txnId: String? = null,
    ): Boolean {
        if (count <= 0 || !granted(context)) return false
        ensureChannel(
            context,
            ACCOUNT_CHANNEL_ID,
            "支出账户确认通知",
            "识别到流水但支出账户未确定时提醒",
        )

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!txnId.isNullOrBlank()) putExtra(EXTRA_OPEN_TXN, txnId)
        }
        val pending = PendingIntent.getActivity(
            context,
            ACCOUNT_NOTIFICATION_ID,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, ACCOUNT_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ledger)
            .setContentTitle("支出账户待确认")
            .setContentText("有 $count 笔流水的支出账户待确认")
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        return try {
            NotificationManagerCompat.from(context)
                .notify(ACCOUNT_NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    /** 微信转账状态变化：对方已收款，或已确认但还缺出账账户。 */
    fun notifyTransfer(context: Context, title: String, body: String): Boolean {
        if (!granted(context)) return false
        ensureChannel(
            context,
            TRANSFER_CHANNEL_ID,
            "微信转账通知",
            "微信转账发起、收款与缺出账账户时提醒",
        )

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pending = PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, TRANSFER_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ledger)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        return try {
            NotificationManagerCompat.from(context).notify(TRANSFER_NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    /** 用户主动分享截图识别后没有产出待入账；不展示截图内容。 */
    fun notifyCaptureMissed(context: Context): Boolean {
        if (!granted(context)) return false
        ensureChannel(
            context,
            CAPTURE_MISSED_CHANNEL_ID,
            "未识别到流水通知",
            "分享截图后没有识别到待入账流水时提醒",
        )

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pending = PendingIntent.getActivity(
            context,
            CAPTURE_MISSED_NOTIFICATION_ID,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CAPTURE_MISSED_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ledger)
            .setContentTitle("未识别到流水")
            .setContentText("这张截图里没有识别到可入账的流水，可以重新截图再试")
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        return try {
            NotificationManagerCompat.from(context)
                .notify(CAPTURE_MISSED_NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    /**
     * 解压码识别结果：识别到哪几个码、自动导入了哪个包、匹配了哪个历史包。
     * 正文可能包含解压码，锁屏按 PRIVATE 隐藏；完整内容用 BigTextStyle 展开。
     */
    fun notifyBillPassword(context: Context, title: String, body: String): Boolean {
        if (!granted(context)) return false
        ensureChannel(
            context,
            PASSWORD_CHANNEL_ID,
            "解压码通知",
            "识别到解压码与自动导入结果时提醒",
        )

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pending = PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, PASSWORD_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ledger)
            .setContentTitle(title)
            .setContentText(body.substringBefore('\n'))
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        return try {
            NotificationManagerCompat.from(context)
                .notify(PASSWORD_NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    fun openSettings(context: Context) {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            }
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:${context.packageName}")
            }
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (_: Exception) {
            // 系统没有对应设置页时保持静默，界面上的状态仍然可见。
        }
    }

    private fun ensureChannel(
        context: Context,
        id: String,
        name: String,
        description: String,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            id,
            name,
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            this.description = description
            setShowBadge(false)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }
}
