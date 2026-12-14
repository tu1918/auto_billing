package online.jjji.flowledger.capture

/** 两个内置来源仍用专用事件类型，其余来源统一走 `page`。 */
internal const val WECHAT_PACKAGE = "com.tencent.mm"
internal const val ALIPAY_PACKAGE = "com.eg.android.AlipayGphone"

/**
 * 触发层范围 + 技术入口守卫：只判断来源、Activity、可编辑页、截断和隐私词。
 * 是否支付页、金额是否完整、页面类型等都交给 Dart 识别器。
 */
object PageGate {
    const val REASON_PACKAGE = "unsupported_package"
    const val REASON_NOT_RESULT_ACTIVITY = "not_result_activity"
    const val REASON_NO_WORDS = "words_not_injected"

    fun accept(snapshot: PageSnapshot): Boolean = rejectReason(snapshot) == null

    fun rejectReason(snapshot: PageSnapshot): String? {
        val rules = PageGateWords.current ?: return REASON_NO_WORDS
        val source = rules.sourceOf(snapshot.packageName) ?: return REASON_PACKAGE
        if (!matchesActivity(snapshot.activity, source)) {
            return REASON_NOT_RESULT_ACTIVITY
        }
        return PageIngressGate.rejectReason(
            editable = snapshot.editable,
            truncated = snapshot.truncated,
            lines = snapshot.lines,
            privacyWords = rules.privacy,
        )
    }

    fun isCancelPage(snapshot: PageSnapshot): Boolean {
        val rules = PageGateWords.current ?: return false
        return snapshot.lines.any { line ->
            rules.cancelPrompts.any { line.contains(it) }
        }
    }

    private fun matchesActivity(
        activity: String,
        source: PageGateWords.Source,
    ): Boolean {
        val lower = activity.lowercase()
        if (source.blockedActivityHints.any { lower.contains(it) }) return false
        if (source.explicitMatch(activity)) return true
        if (activity in source.activities) return true
        if (source.allowAnyActivity) return true
        return source.effectiveHints.any { activity.contains(it) }
    }
}
