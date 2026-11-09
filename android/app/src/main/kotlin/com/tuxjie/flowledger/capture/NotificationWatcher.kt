package com.tuxjie.flowledger.capture

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings

/**
 * 微信 / 支付宝支付通知来源。只在传输层做关键词粗筛，
 * 真正的语义解析留给 Dart。非支付通知不保存正文。
 */
object NotificationWatcher : BillingWatcher {
    override val id = "notify"

    override fun status(context: Context): Map<String, Any?> {
        val permissionGranted = accessEnabled(context)
        return mapOf(
            "running" to permissionGranted,
            "permissionGranted" to permissionGranted,
            "pending" to CaptureStore.pendingCount(context, id),
        )
    }

    override fun requestPermission(context: Context) {
        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (error: Exception) {
            CaptureLog.log(
                context,
                "error",
                "capture.open_notification_settings_failed",
                mapOf("error" to error.message),
            )
            try {
                context.startActivity(
                    Intent(Settings.ACTION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            } catch (_: Exception) {
            }
        }
    }

    override fun enqueue(
        context: Context,
        kind: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?>,
    ) {
        val source = kind
        val title = meta["title"].orEmpty()
        val body = payload
        if (!looksLikePayment(source, title, body)) {
            CaptureLog.log(
                context,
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
            context,
            "info",
            "capture.notification_received",
            mapOf(
                "source" to source,
                "postTime" to occurredAtMs,
                "payload" to body,
            ),
        )
        CaptureStore.enqueue(
            context = context,
            queue = id,
            source = source,
            payload = body,
            occurredAtMs = occurredAtMs,
            meta = meta,
        )
    }

    private fun accessEnabled(context: Context): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        val expected = ComponentName(context, NotificationCaptureService::class.java)
        return enabled.split(':').any {
            ComponentName.unflattenFromString(it) == expected
        }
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

    private val AMOUNT = Regex("""[¥￥]\s*\d|[0-9]+(?:\.[0-9]{1,2})?\s*元""")
}
