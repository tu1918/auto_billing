package com.tuxjie.flowledger.capture

/**
 * 事件去重：同一页只入队一次，挡住打字机式的内容变化事件，
 * 也挡住「退出账单、再点开」时新窗口重复上报同一页。
 * 只防事件风暴，不承担账本去重（账本按事件 id 与单号幂等）。
 *
 * 页面文字会随优惠卡片、加载动画变化，所以身份按「单号 > 窗口」算，
 * 不把正文算进去；同一身份 10 分钟内只认一次，避免把同一笔结果页
 * 的多次刷新记成多笔。
 */
object PageClaim {
    private const val MAX_ENTRIES = 256
    private const val DUPLICATE_WINDOW_MS = 10 * 60 * 1000L

    private val lastSeen = object : LinkedHashMap<String, Long>(MAX_ENTRIES, 0.75f, true) {
        override fun removeEldestEntry(
            eldest: MutableMap.MutableEntry<String, Long>?,
        ): Boolean = size > MAX_ENTRIES
    }

    /** 第一次见到这个页面返回 true；同一页面的后续事件返回 false。 */
    fun claim(snapshot: PageSnapshot, nowMs: Long = System.currentTimeMillis()): Boolean {
        val signature = signatureOf(snapshot)
        synchronized(lastSeen) {
            val previous = lastSeen[signature]
            if (previous != null && nowMs - previous < DUPLICATE_WINDOW_MS) return false
            lastSeen[signature] = nowMs
            return true
        }
    }

    fun signatureOf(snapshot: PageSnapshot): String {
        val identity = PageFields.orderId(snapshot.lines)
            ?.let { "order:$it" }
            ?: "window:${snapshot.windowId}:${snapshot.activity}"
        return listOf(snapshot.packageName, identity).joinToString("|")
    }
}
