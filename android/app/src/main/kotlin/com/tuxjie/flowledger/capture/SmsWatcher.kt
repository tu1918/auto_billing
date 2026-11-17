package com.tuxjie.flowledger.capture

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager

/**
 * 银行短信来源。只把看起来像银行通知的短信放进队列；
 * 其他短信只在日志里记一条元数据，不保存正文。
 */
object SmsWatcher : BillingWatcher {
    override val id = "sms"

    const val SMS_PERMISSION_REQUEST = 1001

    override fun status(context: Context): Map<String, Any?> {
        val permissionGranted = permissionGranted(context)
        return mapOf(
            "running" to permissionGranted,
            "permissionGranted" to permissionGranted,
            "pending" to CaptureStore.pendingCount(context, id),
        )
    }

    fun isGranted(context: Context): Boolean = permissionGranted(context)

    override fun requestPermission(context: Context) {
        if (permissionGranted(context)) {
            CaptureLog.log(context, "info", "capture.sms_permission_already")
            return
        }
        CaptureLog.log(context, "info", "capture.sms_permission_requested")
        val activity = context as? Activity ?: return
        activity.requestPermissions(
            arrayOf(Manifest.permission.RECEIVE_SMS),
            SMS_PERMISSION_REQUEST,
        )
    }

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
                "payload" to body,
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

    private fun permissionGranted(context: Context): Boolean =
        context.checkSelfPermission(Manifest.permission.RECEIVE_SMS) ==
            PackageManager.PERMISSION_GRANTED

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
