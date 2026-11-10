package com.tuxjie.flowledger.capture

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
        return next.isWhitespace() || SEPARATORS.contains(next)
    }

    private fun stripSeparators(text: String): String {
        var rest = text.trimStart()
        while (rest.isNotEmpty() && SEPARATORS.contains(rest[0])) {
            rest = rest.substring(1).trimStart()
        }
        return rest.trim()
    }
}
