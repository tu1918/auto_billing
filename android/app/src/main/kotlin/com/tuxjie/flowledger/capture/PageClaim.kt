package com.tuxjie.flowledger.capture

import java.security.MessageDigest

/**
 * 事件去重：同一页文本只入队一次，挡住打字机式的内容变化事件，
 * 也挡住「退出账单、再点开」时新窗口重复上报同一页。
 * 只防事件风暴，不承担账本去重（账本按事件 id 与单号幂等）。
 */
object PageClaim {
    private const val MAX_ENTRIES = 256
    private val whitespace = Regex("\\s+")

    private val claimed = object : LinkedHashMap<String, Unit>(MAX_ENTRIES, 0.75f, true) {
        override fun removeEldestEntry(
            eldest: MutableMap.MutableEntry<String, Unit>?,
        ): Boolean = size > MAX_ENTRIES
    }

    /** 第一次见到这个页面返回 true；同一页面的后续事件返回 false。 */
    fun claim(snapshot: PageSnapshot): Boolean {
        val signature = signatureOf(snapshot)
        synchronized(claimed) {
            if (claimed.containsKey(signature)) return false
            claimed[signature] = Unit
            return true
        }
    }

    fun signatureOf(snapshot: PageSnapshot): String {
        val text = snapshot.lines.joinToString("\n").replace(whitespace, " ").trim()
        // 有单号时用单号做身份：重新打开同一张账单会换窗口，但单号与文字
        // 相同，应该视为同一页。没有单号时仍按窗口区分，避免把两笔同额
        // 真实支付（结果页文字一模一样）吞掉一笔。
        val identity = PageFields.orderId(snapshot.lines)
            ?.let { "order:$it" }
            ?: "window:${snapshot.windowId}"
        val raw = listOf(
            snapshot.packageName,
            snapshot.activity,
            identity,
            text,
        ).joinToString("|")
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(raw.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { byte ->
            (byte.toInt() and 0xFF).toString(16).padStart(2, '0')
        }
    }
}
