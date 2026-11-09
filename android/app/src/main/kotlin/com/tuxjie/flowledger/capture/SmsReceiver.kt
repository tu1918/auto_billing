package com.tuxjie.flowledger.capture

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony

/**
 * 银行短信采集。只把看起来像银行通知的短信放进队列；
 * 其他短信只在日志里记一条元数据，不保存正文。
 */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return

        val messages = try {
            Telephony.Sms.Intents.getMessagesFromIntent(intent)
        } catch (error: Exception) {
            CaptureLog.log(
                context,
                "error",
                "capture.sms_read_failed",
                mapOf("error" to error.message),
            )
            return
        } ?: return
        if (messages.isEmpty()) return

        val body = messages.joinToString("") { it.messageBody ?: "" }
        val sender = messages.firstOrNull()?.originatingAddress ?: "unknown"
        val occurredAtMs =
            messages.firstOrNull()?.timestampMillis ?: System.currentTimeMillis()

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
                "payload" to body,
            ),
        )
        CaptureStore.enqueue(
            context = context,
            queue = "sms",
            source = "bankSms",
            payload = body,
            occurredAtMs = occurredAtMs,
            meta = mapOf("sender" to sender),
        )
    }

    private fun looksLikeBankSms(sender: String, body: String): Boolean {
        if (BANK_NAMES.any { body.contains(it) || sender.contains(it) }) return true
        return body.contains("银行") &&
            (body.contains("余额") || body.contains("尾号") || body.contains("账户"))
    }

    private fun maskSender(sender: String): String =
        if (sender.length <= 4) "***" else "***" + sender.takeLast(4)

    private companion object {
        val BANK_NAMES = listOf(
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
}
