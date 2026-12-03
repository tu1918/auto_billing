package online.jjji.flowledger.capture

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * 微信 / 支付宝支付通知的系统入口：只组装事件原文与元数据，
 * 是否入队交给 [NotificationWatcher]。
 */
class NotificationCaptureService : NotificationListenerService() {
    override fun onListenerConnected() {
        super.onListenerConnected()
        CaptureServiceControl.setConnected(CaptureServiceKind.NOTIFICATION, true)
        CaptureLog.log(this, "info", "capture.listener_connected")
    }

    override fun onListenerDisconnected() {
        CaptureServiceControl.setConnected(CaptureServiceKind.NOTIFICATION, false)
        super.onListenerDisconnected()
        CaptureLog.log(this, "warning", "capture.listener_disconnected")
        CaptureServiceControl.maintain(this, CaptureServiceKind.NOTIFICATION.queue)
    }

    override fun onDestroy() {
        CaptureServiceControl.setConnected(CaptureServiceKind.NOTIFICATION, false)
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        super.onNotificationPosted(sbn)
        if (!PrivacyGate.granted(this)) return
        try {
            handleNotification(sbn)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.notification_failed",
                mapOf(
                    "package" to sbn.packageName,
                    "error" to error.message,
                ),
            )
        }
    }

    private fun handleNotification(sbn: StatusBarNotification) {
        if (sbn.packageName !in MONITORED_PACKAGES) return

        val source = when (sbn.packageName) {
            "com.tencent.mm" -> "wechatNotify"
            "com.eg.android.AlipayGphone" -> "alipayNotify"
            else -> return
        }

        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()
        val subText = extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString().orEmpty()
        val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            ?.joinToString(" ")
            .orEmpty()
        val body = listOf(title, subText, bigText.ifBlank { text }, lines)
            .filter { it.isNotBlank() }
            .joinToString("\n")

        WatcherRegistry.notification.enqueue(
            context = this,
            kind = source,
            payload = body,
            occurredAtMs = sbn.postTime,
            meta = mapOf(
                "package" to sbn.packageName,
                "title" to title,
            ),
        )
    }

    private companion object {
        val MONITORED_PACKAGES = setOf(
            "com.tencent.mm",
            "com.eg.android.AlipayGphone",
        )
    }
}
