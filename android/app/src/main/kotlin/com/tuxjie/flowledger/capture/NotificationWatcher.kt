package com.tuxjie.flowledger.capture

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings

/**
 * 微信 / 支付宝支付通知来源。只在传输层做关键词粗筛，
 * 真正的语义解析留给 Dart。非支付通知不保存正文：被拒时只记脱敏痕迹
 * （数字换成 #、标题不落正文），用来判断某种通知值不值得补规则。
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
        for (candidate in candidates) {
            try {
                context.startActivity(
                    Intent(candidate).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return
            } catch (error: Exception) {
                CaptureLog.log(
                    context,
                    "warning",
                    "capture.open_notification_settings_failed",
                    mapOf("error" to error.message),
                )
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
            val text = "$title\n$body"
            CaptureLog.log(
                context,
                "debug",
                "capture.notification_ignored",
                mapOf(
                    "source" to source,
                    "titleLength" to title.length,
                    "length" to body.length,
                    "titleKeyword" to WECHAT_TITLES.plus(ALIPAY_TITLES)
                        .firstOrNull { title.contains(it) },
                    "words" to PREVIEW_WORDS.filter { text.contains(it) },
                    "hasAmount" to AMOUNT.containsMatchIn(text),
                    "preview" to previewOf(body.removePrefix(title)),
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
        // 「续费提醒」常同时出现「已续费」；只有明确写出已续费 / 续费成功时
        // 才把提醒类词当成已发生，否则整条丢掉。
        val renewed = RENEWAL_DONE.any { text.contains(it) }
        if (!renewed && IGNORE.containsMatchIn(text)) return false
        // 微信转账的终态通知常只有「对方已收款 / 已退还 / 已过期」，不带金额；
        // 放行范围只认「微信转账 + 终态词」，待收款与转入仍要求金额。
        if (source == "wechatNotify" &&
            (text.contains("微信转账") || text.contains("[转账]")) &&
            WECHAT_TRANSFER_TERMINAL.any { text.contains(it) }
        ) return true
        if (!AMOUNT.containsMatchIn(text)) return false
        return when (source) {
            "wechatNotify" ->
                WECHAT_TITLES.any { title.contains(it) } ||
                    text.contains("微信支付") ||
                    text.contains("微信收款") ||
                    text.contains("付款金额") ||
                    PAYMENT_WORDS.any { text.contains(it) }
            "alipayNotify" ->
                ALIPAY_TITLES.any { title.contains(it) } ||
                    text.contains("支付宝") ||
                    PAYMENT_WORDS.any { text.contains(it) }
            else -> false
        }
    }

    /** 标题是官方支付通道时不再要求正文出现 App 名称。 */
    private val WECHAT_TITLES = listOf("微信支付", "微信收款", "微信收款助手")

    /** 微信转账终态：无金额也要放行，交给 Dart 状态机匹配。 */
    private val WECHAT_TRANSFER_TERMINAL =
        listOf("已收款", "已被接收", "已退还", "已退回", "已过期")
    private val ALIPAY_TITLES = listOf("交易提醒", "支付宝", "小荷包资金变动提醒")

    /** 支付宝通知常用「你有一笔47.40元的支出」，只说「支出」不说「支付」。 */
    private val PAYMENT_WORDS = listOf(
        "支付成功",
        "付款成功",
        "交易成功",
        "转账成功",
        "已支付",
        "支付完成",
        "付款完成",
        "收款到账",
        "收款成功",
        "收入",
        "支出",
        "消费",
        // 会员自动续费：标题常常是服务号名称（腾讯视频等），只有正文写「已续费」。
        "续费",
    )

    /** 明确已经发生的续费动作，用来豁免「续费提醒」类忽略词。 */
    private val RENEWAL_DONE = listOf("已续费", "续费成功", "自动续费成功")

    /**
     * 被拒通知的脱敏预览：金额数字串换成 #，其余原样但截断。
     * 微信转账通知常写成「【转账】12.00」这类不带货币标记的样子，
     * 只有留下形状才知道该补哪条规则。
     */
    private fun previewOf(text: String): String = text
        .replace(Regex("[0-9][0-9,]*\\.?[0-9]*"), "#")
        .replace(Regex("\\s+"), " ")
        .trim()
        .take(PREVIEW_LIMIT)

    private const val PREVIEW_LIMIT = 48
    private val PREVIEW_WORDS = listOf(
        "转账",
        "请收款",
        "待收款",
        "已收款",
        "收款",
        "到账",
        "微信支付",
        "微信零钱",
        "续费",
        "支出",
        "付款",
        "元",
        "¥",
    )

    /** 待支付、失败与验证码不是已经发生的流水。 */
    private val IGNORE = Regex(
        "待支付|未支付|还未支付|支付失败|付款失败|扣款失败|交易关闭|验证码|" +
            "即将续费|待续费|续费失败|续费提醒",
    )

    private val AMOUNT = Regex(
        """[¥￥]\s*\d|(?:人民币|RMB|CNY)\s*\d|\d+(?:\.\d{1,2})?\s*[元块圆]""",
        RegexOption.IGNORE_CASE,
    )
}
