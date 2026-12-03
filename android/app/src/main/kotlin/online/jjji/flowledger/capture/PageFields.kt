package online.jjji.flowledger.capture

/**
 * 页面文本里的字段读取。无障碍节点常把标签和值拆成两行，
 * 这里只服务于 meta 里的单号，语义解析仍在 Dart 的 parsePaymentPage。
 */
object PageFields {
    private val ORDER_LABELS = listOf(
        "交易单号",
        "交易号",
        "转账单号",
        "订单号",
        "订单编号",
        "商户单号",
        "商家订单号",
        "流水号",
    )
    private val ORDER_VALUE = Regex("[A-Za-z0-9][A-Za-z0-9_-]*")
    private val SEPARATORS = setOf(':', '：', '·', '•')

    private val TIME_LABELS = listOf(
        "支付时间",
        "付款时间",
        "交易时间",
        "转账时间",
        "完成时间",
        "创建时间",
    )
    private val METHOD_LABELS = listOf(
        "付款方式",
        "支付方式",
        "交易方式",
        "扣款方式",
        "付款账户",
        "支付账户",
        "支付渠道",
        "收款方式",
    )
    private val COUNTERPARTY_LABELS = listOf(
        "商户全称",
        "商户名称",
        "收款方",
        "收款人",
        "付款方",
        "交易对方",
        "对方名称",
        "提现到",
    )
    private val ALL_LABELS =
        ORDER_LABELS + TIME_LABELS + METHOD_LABELS + COUNTERPARTY_LABELS

    fun hasOrderId(lines: List<String>): Boolean =
        ORDER_LABELS.any { label -> lines.any { it.trim().startsWith(label) } }

    /** 详情页至少要露出订单号，或同时露出时间与付款方式，才值得当补充证据。 */
    fun hasDetailFields(lines: List<String>): Boolean {
        if (hasOrderId(lines)) return true
        val hasTime = TIME_LABELS.any { label ->
            lines.any { it.trim().startsWith(label) }
        }
        val hasMethod = METHOD_LABELS.any { label ->
            lines.any { it.trim().startsWith(label) }
        }
        return hasTime && hasMethod
    }

    /** 详情页标题出现在页面第一行，且页面确实带订单号标签。 */
    fun looksLikeDetail(
        lines: List<String>,
        detailTitles: List<String>,
    ): Boolean {
        // 只认页面第一行的标题，避免把结果页上的「账单详情」入口当成详情页。
        val first = lines.firstOrNull { it.trim().isNotEmpty() }?.trim()
        val titled = first != null &&
            detailTitles.any { title -> first.startsWith(title) }
        return titled && hasOrderId(lines)
    }

    fun hasDetailTitle(
        lines: List<String>,
        detailTitles: List<String>,
    ): Boolean = lines.any { line ->
        val text = line.trim()
        detailTitles.any { title -> text == title || text.startsWith(title) }
    }

    private val RESULT_ACTION_WORDS = listOf(
        "完成",
        "回首页",
        "返回商家",
        "返回首页",
        "完成并返回",
    )

    /** 结果页底部的「完成 / 回首页 / 返回商家」；详情页一般没有这些按钮。 */
    fun hasResultActions(lines: List<String>): Boolean = lines.any { line ->
        val text = line.trim()
        RESULT_ACTION_WORDS.any { word ->
            text == word || text.startsWith("$word ")
        }
    }

    /**
     * 页面已补到的字段指纹。只用来判断「展开后是否真的有新信息」，
     * 不参与语义解析；加载动画、优惠卡片变化不会触发重新入队。
     */
    fun fingerprint(
        lines: List<String>,
        hiddenLines: List<String>,
    ): String {
        val all = lines + hiddenLines
        return listOf(
            orderId(all).orEmpty(),
            valueForLabels(all, TIME_LABELS).orEmpty(),
            valueForLabels(all, METHOD_LABELS).orEmpty(),
            valueForLabels(all, COUNTERPARTY_LABELS).orEmpty(),
        ).joinToString("|")
    }

    private fun valueForLabels(
        lines: List<String>,
        labels: List<String>,
    ): String? {
        for (label in labels) {
            for (index in lines.indices) {
                val value = valueFollowing(lines, index, label) ?: continue
                return value.take(80)
            }
        }
        return null
    }

    private fun valueFollowing(
        lines: List<String>,
        index: Int,
        label: String,
    ): String? {
        val line = lines[index].trim()
        if (!startsWithLabel(line, label)) return null

        val inline = stripSeparators(line.substring(label.length))
        if (inline.isNotEmpty()) return inline

        for (i in index + 1 until lines.size) {
            val next = lines[i].trim()
            if (next.isEmpty()) continue
            if (ALL_LABELS.any { startsWithLabel(next, it) }) break
            return next
        }
        return null
    }

    fun orderId(lines: List<String>): String? {
        for (label in ORDER_LABELS) {
            for (index in lines.indices) {
                val value = valueAt(lines, index, label) ?: continue
                return ORDER_VALUE.find(value)?.value
            }
        }
        return null
    }

    /** 标签必须从行首开始，并以分隔符或空白结尾，避免「付款方」吃掉「付款方式」。 */
    fun valueAt(lines: List<String>, index: Int, label: String): String? {
        val line = lines[index].trim()
        if (!startsWithLabel(line, label)) return null

        val inline = stripSeparators(line.substring(label.length))
        if (inline.isNotEmpty()) return inline

        for (i in index + 1 until lines.size) {
            val next = lines[i].trim()
            if (next.isEmpty()) continue
            if (ORDER_LABELS.any { startsWithLabel(next, it) }) break
            return next
        }
        return null
    }

    private fun startsWithLabel(line: String, label: String): Boolean {
        if (!line.startsWith(label)) return false
        if (line.length == label.length) return true
        val next = line[label.length]
        if (next.isWhitespace() || SEPARATORS.contains(next)) return true
        // 「交易单号4200」这种没有分隔符的写法仍按标签读；但如果这一行
        // 其实是更长的标签（付款方式 vs 付款方），就不能吃掉后半截。
        return ALL_LABELS.none { it.length > label.length && line.startsWith(it) }
    }

    private fun stripSeparators(text: String): String {
        var rest = text.trimStart()
        while (rest.isNotEmpty() && SEPARATORS.contains(rest[0])) {
            rest = rest.substring(1).trimStart()
        }
        return rest.trim()
    }
}
