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

    private val currencyMarkers = listOf("¥", "￥", "元")

    fun accept(snapshot: PageSnapshot): Boolean = rejectReason(snapshot) == null

    /** 通过返回 null，否则返回不能入队的原因，写进 capture.page_rejected。 */
    fun rejectReason(snapshot: PageSnapshot): String? {
        if (snapshot.packageName !in PAGE_PACKAGES) return REASON_PACKAGE
        if (snapshot.editable) return REASON_EDITABLE
        if (snapshot.truncated) return REASON_TRUNCATED
        if (historyActivity.containsMatchIn(snapshot.activity)) return REASON_ACTIVITY
        if (snapshot.lines.any { line -> rejectWords.any { line.contains(it) } }) {
            return REASON_REJECT_WORD
        }
        if (!snapshot.lines.any { line -> successWords.any { line.contains(it) } }) {
            return REASON_SUCCESS_WORD
        }
        if (!snapshot.lines.any { line -> currencyMarkers.any { line.contains(it) } }) {
            return REASON_CURRENCY
        }
        return null
    }

    /** 内容变化事件自带的文本里出现成功词时，才值得去读整页。 */
    fun looksRelevant(text: String): Boolean = successWords.any { text.contains(it) }
}
