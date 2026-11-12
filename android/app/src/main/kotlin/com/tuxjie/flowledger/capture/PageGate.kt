package com.tuxjie.flowledger.capture

internal const val WECHAT_PACKAGE = "com.tencent.mm"
internal const val ALIPAY_PACKAGE = "com.eg.android.AlipayGphone"
internal val PAGE_PACKAGES = setOf(WECHAT_PACKAGE, ALIPAY_PACKAGE)

/**
 * 传输层粗筛：只看「这页像不像微信 / 支付宝的支付结果页」。
 * 不含收支方向、账户、转账等语义判断，那些留给 Dart 的 parsePaymentPage。
 */
object PageGate {
    const val REASON_PACKAGE = "unsupported_package"
    const val REASON_EDITABLE = "editable"
    const val REASON_TRUNCATED = "truncated"
    const val REASON_ACTIVITY = "history_activity"
    const val REASON_NOT_RESULT_ACTIVITY = "not_result_activity"
    const val REASON_REJECT_WORD = "reject_word"
    const val REASON_SUCCESS_WORD = "no_success_word"
    const val REASON_CURRENCY = "no_currency"

    /** 结果页的提示语。收款类的两条与支出类并列，不在采集侧判断方向。 */
    private val successWords = listOf(
        "支付成功",
        "付款成功",
        "交易成功",
        "转账成功",
        "对方已收款",
        "已被接收",
        "收款到账",
        "收款成功",
        "已支付",
        "支付完成",
        "付款完成",
        "已付款",
    )

    /**
     * 密码、验证码、确认支付都是「还没付款」的页面；
     * 失败、关闭、退款与「全部账单」是历史或未完成页面，读进来也只会变成解析问题。
     */
    private val rejectWords = listOf(
        "密码",
        "验证码",
        "确认支付",
        "确认付款",
        "支付失败",
        "交易关闭",
        "已退还",
        "退款中",
        "待支付",
        "全部账单",
    )

    /** 「账单详情」「交易详情」是结果页上的入口链接，不能当拒绝词；历史页按 Activity 排除。 */
    private val historyActivity = Regex(
        "detail|orderinfo|billhistory|transactionrecord",
        RegexOption.IGNORE_CASE,
    )

    /** 微信结果页只有 H5 容器、扫一扫结果页和几个支付相关 Activity；聊天与列表一律不读。 */
    private val wechatResultActivities = setOf(
        "com.tencent.mm.framework.app.UIPageFragmentActivity",
        "com.tencent.mm.plugin.lite.ui.WxaLiteAppTransparentLiteUI",
        "com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI",
    )
    private val wechatResultActivityHints = listOf(
        ".wallet.",
        ".wallet_core.",
        ".remittance.",
        ".wxpay.",
        ".webview.ui.tools.",
    )

    /** 支付宝的聊天/消息/首页都带这些词；其余 `com.alipay.*` 页面才可能是结果页。 */
    private val alipayBlockedActivityHints = listOf(
        "messagebox",
        "chat",
        "launcher",
        "conversation",
        // 支付宝首页的 Activity 叫 AlipayLogin，消息卡片里会带「付款成功￥xx」，
        // 不排掉就会把几小时前的旧消息当成一笔新支付。
        "alipaylogin",
    )
    private val alipayActivityPrefixes = listOf("com.alipay.", "com.eg.android.AlipayGphone.")

    private val currencyMarkers = listOf("¥", "￥", "元")

    /** 无障碍节点可能只给「49.92」一行，没有货币符号。 */
    private val bareAmount = Regex("""^[+\-−]?\d{1,9}\.\d{1,2}$""")

    /** 标签后跟数字的金额也算货币证据：支付宝收款页常见「收款金额 5.00」这种没有符号的写法。 */
    private val amountLabels = listOf(
        "实付款",
        "实付金额",
        "实际支付",
        "支付金额",
        "付款金额",
        "转账金额",
        "收款金额",
    )
    private val labelledAmount = Regex(
        "(?:" + amountLabels.joinToString("|") + ").*[0-9]",
    )

    fun accept(snapshot: PageSnapshot): Boolean = rejectReason(snapshot) == null

    /** 通过返回 null，否则返回不能入队的原因，写进 capture.page_rejected。 */
    fun rejectReason(snapshot: PageSnapshot): String? {
        if (snapshot.packageName !in PAGE_PACKAGES) return REASON_PACKAGE
        if (snapshot.editable) return REASON_EDITABLE
        if (snapshot.truncated) return REASON_TRUNCATED
        if (historyActivity.containsMatchIn(snapshot.activity)) return REASON_ACTIVITY
        if (!isResultActivity(snapshot.packageName, snapshot.activity)) {
            return REASON_NOT_RESULT_ACTIVITY
        }
        if (snapshot.lines.any { line -> rejectWords.any { line.contains(it) } }) {
            return REASON_REJECT_WORD
        }
        if (!snapshot.lines.any { line -> successWords.any { line.contains(it) } }) {
            return REASON_SUCCESS_WORD
        }
        if (!hasCurrencyEvidence(snapshot.lines)) return REASON_CURRENCY
        return null
    }

    /** 内容变化事件自带的文本里出现成功词时，才值得去读整页。 */
    fun looksRelevant(text: String): Boolean = successWords.any { text.contains(it) }

    private fun isResultActivity(packageName: String, activity: String): Boolean =
        when (packageName) {
            WECHAT_PACKAGE ->
                activity in wechatResultActivities ||
                    wechatResultActivityHints.any { activity.contains(it) }
            ALIPAY_PACKAGE -> {
                val lower = activity.lowercase()
                alipayBlockedActivityHints.none { lower.contains(it) } &&
                    alipayActivityPrefixes.any { activity.startsWith(it) }
            }
            else -> false
        }

    private fun hasCurrencyEvidence(lines: List<String>): Boolean =
        lines.any { line ->
            currencyMarkers.any { line.contains(it) } ||
                labelledAmount.containsMatchIn(line) ||
                bareAmount.matches(line.trim())
        }
}
