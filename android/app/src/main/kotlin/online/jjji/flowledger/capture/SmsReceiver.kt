package online.jjji.flowledger.capture

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony

/**
 * 银行短信的系统入口：取出短信原文与发送方，
 * 是否入队交给 [SmsWatcher]。
 */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        if (!PrivacyGate.granted(context)) return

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

        WatcherRegistry.sms.enqueue(
            context = context,
            kind = "bankSms",
            payload = body,
            occurredAtMs = occurredAtMs,
            meta = mapOf("sender" to sender),
        )
    }
}
