package online.jjji.flowledger.capture

/** 两个内置来源仍用专用事件类型，其余来源统一走 `page`。 */
internal const val WECHAT_PACKAGE = "com.tencent.mm"
internal const val ALIPAY_PACKAGE = "com.eg.android.AlipayGphone"

/**
 * 传输层粗筛：只看「这页像不像某个已配置来源的结果页、值不值得读」。
 * 收支方向、账户、转账、金额是否唯一都留给 Dart 的 parsePaymentPage，
 * 两边各写一套语义判断只会在改版时漂移。
 *
 * 包名、Activity、提示词全部由 [PageGateWords] 从 Dart 注入。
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
    const val REASON_NO_WORDS = "words_not_injected"
    const val REASON_DETAIL_NO_VISIT = "detail_no_recent_visit"
    const val REASON_DETAIL_NO_FIELDS = "detail_no_fields"

    /** 金额、日期、单号都含数字；是否有钱交给 Dart 判断，这里只挡纯文字页面。 */
    private val digit = Regex("\\d")

    fun accept(snapshot: PageSnapshot): Boolean = rejectReason(snapshot) == null

    /** 通过返回 null，否则返回不能入队的原因，写进 capture.page_rejected。 */
    fun rejectReason(snapshot: PageSnapshot): String? {
        if (snapshot.editable) return REASON_EDITABLE
        if (snapshot.truncated) return REASON_TRUNCATED
        val rules = PageGateWords.current ?: return REASON_NO_WORDS
        val source = rules.sourceOf(snapshot.packageName) ?: return REASON_PACKAGE
        // 适配文件点名的 Activity 是显式声明，优先于历史页正则。
        // 黑名单与隐私词仍然先拦，扩展无法绕过。
        if (!source.explicitMatch(snapshot.activity) &&
            rules.historyActivity?.containsMatchIn(snapshot.activity) == true
        ) {
            return REASON_ACTIVITY
        }
        if (!matchesActivity(snapshot.activity, source)) {
            return REASON_NOT_RESULT_ACTIVITY
        }
        if (snapshot.lines.any { line -> rules.privacy.any { line.contains(it) } }) {
            return REASON_REJECT_WORD
        }
        if (!snapshot.lines.any { line -> rules.prompts.any { line.contains(it) } }) {
            return REASON_SUCCESS_WORD
        }
        if (!snapshot.lines.any { digit.containsMatchIn(it) }) return REASON_CURRENCY
        return null
    }

    /** 内容变化事件自带的文本里出现提示词时，才值得去读整页。 */
    fun looksRelevant(text: String): Boolean =
        PageGateWords.current?.prompts?.any { text.contains(it) } == true ||
            isCancelText(text)

    /** 取消付款的结果页：没有成功词，但仍要读出来清空当前识别的账户。 */
    fun isCancelPage(snapshot: PageSnapshot): Boolean {
        val rules = PageGateWords.current ?: return false
        return snapshot.lines.any { line ->
            rules.cancelPrompts.any { line.contains(it) }
        }
    }

    private fun isCancelText(text: String): Boolean {
        val rules = PageGateWords.current ?: return false
        return rules.cancelPrompts.any { text.contains(it) }
    }

    fun hasDetailTitle(snapshot: PageSnapshot): Boolean {
        val rules = PageGateWords.current ?: return false
        return PageFields.hasDetailTitle(snapshot.lines, rules.detailTitles)
    }

    fun hasResultActions(snapshot: PageSnapshot): Boolean =
        PageFields.hasResultActions(snapshot.lines)

    fun isDetailActivity(snapshot: PageSnapshot): Boolean {
        val rules = PageGateWords.current ?: return false
        val source = rules.sourceOf(snapshot.packageName)
        if (source?.explicitMatch(snapshot.activity) == true) return false
        return rules.historyActivity?.containsMatchIn(snapshot.activity) == true
    }

    /**
     * 详情页只作为补充证据：必须紧跟在一次已接受的结果页之后，
     * 且页面里确实有单号或「时间 + 付款方式」，否则仍按历史页拒收。
     */
    fun detailRejectReason(
        snapshot: PageSnapshot,
        hasRecentVisit: Boolean,
    ): String? {
        val rules = PageGateWords.current ?: return REASON_NO_WORDS
        if (!hasRecentVisit) return REASON_DETAIL_NO_VISIT
        if (snapshot.editable) return REASON_EDITABLE
        if (snapshot.truncated) return REASON_TRUNCATED
        if (rules.sourceOf(snapshot.packageName) == null) return REASON_PACKAGE
        val all = snapshot.lines + snapshot.hiddenLines
        if (all.any { line -> rules.privacy.any { line.contains(it) } }) {
            return REASON_REJECT_WORD
        }
        // 没有详情标题的历史页，如果顶部就是「全部账单」，那是列表，不是单笔详情。
        val titled = PageFields.looksLikeDetail(snapshot.lines, rules.detailTitles)
        if (!titled &&
            snapshot.lines.take(6).any { it.contains("全部账单") }
        ) {
            return REASON_DETAIL_NO_FIELDS
        }
        if (!PageFields.hasDetailFields(all)) return REASON_DETAIL_NO_FIELDS
        if (!all.any { digit.containsMatchIn(it) }) return REASON_DETAIL_NO_FIELDS
        return null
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
