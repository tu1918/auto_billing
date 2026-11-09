package com.tuxjie.flowledger.capture

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * 微信 / 支付宝支付通知采集。只在传输层做包名与关键词粗筛，
 * 真正的语义解析留给 Dart。非支付通知不保存正文。
 */
class NotificationCaptureService : NotificationListenerService() {
    override fun onListenerConnected() {
        super.onListenerConnected()
        CaptureLog.log(this, "info", "capture.listener_connected")
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        CaptureLog.log(this, "warning", "capture.listener_disconnected")
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        super.onNotificationPosted(sbn)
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

        if (!looksLikePayment(source, title, body)) {
            CaptureLog.log(
                this,
                "debug",
                "capture.notification_ignored",
                mapOf(
                    "source" to source,
                    "titleLength" to title.length,
                    "length" to body.length,
                ),
            )
            return
        }

        CaptureLog.log(
            this,
            "info",
            "capture.notification_received",
            mapOf(
                "source" to source,
                "postTime" to sbn.postTime,
                "payload" to body,
            ),
        )
        CaptureStore.enqueue(
            context = this,
            queue = "notify",
            source = source,
            payload = body,
            occurredAtMs = sbn.postTime,
            meta = mapOf(
                "package" to sbn.packageName,
                "title" to title,
            ),
        )
    }

    private fun looksLikePayment(source: String, title: String, body: String): Boolean {
        val text = "$title\n$body"
        if (!AMOUNT.containsMatchIn(text)) return false
        return when (source) {
            "wechatNotify" ->
                title.contains("微信支付") ||
                    title.contains("微信收款") ||
                    text.contains("微信支付") ||
                    text.contains("支付成功") ||
                    text.contains("收款到账")
            "alipayNotify" ->
                title.contains("支付宝") ||
                    text.contains("支付宝") ||
                    text.contains("支付成功") ||
                    text.contains("付款成功") ||
                    text.contains("收款到账")
            else -> false
        }
    }

    private companion object {
        val MONITORED_PACKAGES = setOf(
            "com.tencent.mm",
            "com.eg.android.AlipayGphone",
        )
        val AMOUNT = Regex("""[¥￥]\s*\d|[0-9]+(?:\.[0-9]{1,2})?\s*元""")
    }
}
