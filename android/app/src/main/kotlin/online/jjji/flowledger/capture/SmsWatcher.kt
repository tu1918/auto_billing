package online.jjji.flowledger.capture

import android.content.Context

/**
 * 银行短信来源。只把看起来像银行通知的短信放进队列；
 * 其他短信只在日志里记一条元数据，不保存正文。
 */
object SmsWatcher : BillingWatcher {
    override val id = "sms"

    override fun enqueue(
        context: Context,
        kind: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?>,
    ) {
        val sender = meta["sender"] ?: "unknown"
        val body = payload
        if (!looksLikeBankSms(sender, body)) {
            CaptureLog.log(
                context,
                "debug",
                "capture.sms_ignored",
                mapOf(
                    "sender" to maskSender(sender),
                    "length" to body.length,
                ),
            )
            return
        }

        CaptureLog.log(
            context,
            "info",
            "capture.sms_received",
            mapOf(
                "sender" to maskSender(sender),
                "length" to body.length,
            ),
        )
        CaptureStore.enqueue(
            context = context,
            queue = id,
            source = kind,
            payload = body,
            occurredAtMs = occurredAtMs,
            meta = meta,
        )
    }

    private fun looksLikeBankSms(sender: String, body: String): Boolean {
        if (BANK_NAMES.any { body.contains(it) || sender.contains(it) }) return true
        return body.contains("银行") &&
            (body.contains("余额") || body.contains("尾号") || body.contains("账户"))
    }

    private fun maskSender(sender: String): String =
        if (sender.length <= 4) "***" else "***" + sender.takeLast(4)

    private val BANK_NAMES = listOf(
        "招商银行",
        "工商银行",
        "建设银行",
        "中国银行",
        "农业银行",
        "交通银行",
        "中信银行",
        "浦发银行",
        "民生银行",
        "兴业银行",
        "平安银行",
        "光大银行",
        "广发银行",
        "华夏银行",
        "邮储银行",
        "邮政储蓄银行",
    )
}
