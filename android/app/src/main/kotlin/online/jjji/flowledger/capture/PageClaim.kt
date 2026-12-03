package online.jjji.flowledger.capture

import java.util.UUID

/** 一次页面读取的归属：新的一笔、重复读取，还是给已有页面补字段。 */
enum class ClaimKind { NEW, DUPLICATE, ENRICHMENT }

final class ClaimOutcome(
    val kind: ClaimKind,
    val visitId: String? = null,
)

/**
 * 页面停留（visit）跟踪与事件去重。
 *
 * - 第一次接受的页面生成 visitId，后续同一窗口的内容变化归到同一次停留。
 * - 页面文字不变（加载动画、优惠卡片）不重复入队；订单号、时间、付款方式
 *   等字段真的多出来时，才作为补充证据再入队一次。
 * - 用户从结果页点进详情页时，详情页借用最近一次停留的 visitId，只补字段。
 * - 同一单号 10 分钟内只认一次，避免「退出再点开」重复上报。
 *
 * 这里只防事件风暴，不承担账本去重（账本按事件 id 与单号幂等）。
 */
object PageClaim {
    private const val MAX_ENTRIES = 256
    private const val DUPLICATE_WINDOW_MS = 10 * 60 * 1000L
    private const val VISIT_WINDOW_MS = 10 * 60 * 1000L
    private const val DETAIL_WINDOW_MS = 5 * 60 * 1000L
    private const val ENRICH_INTERVAL_MS = 400L

    private final class Visit(
        val visitId: String,
        val packageName: String,
        val windowId: Int,
        val activity: String,
        var fingerprint: String,
        var lastEnqueueMs: Long,
        val startedAtMs: Long,
    )

    private val lastSeen = object : LinkedHashMap<String, Long>(MAX_ENTRIES, 0.75f, true) {
        override fun removeEldestEntry(
            eldest: MutableMap.MutableEntry<String, Long>?,
        ): Boolean = size > MAX_ENTRIES
    }
    private val visitsByWindow = HashMap<String, Visit>()
    private val visitsByPackage = HashMap<String, Visit>()
    private val detailWindows = HashMap<String, Long>()

    /** 第一次见到这个页面返回 NEW；同一页面的后续读取返回 DUPLICATE 或 ENRICHMENT。 */
    fun claim(
        snapshot: PageSnapshot,
        nowMs: Long = System.currentTimeMillis(),
    ): ClaimOutcome = synchronized(visitsByWindow) {
        prune(nowMs)
        val key = windowKey(snapshot.windowId, snapshot.activity)
        val fingerprint = PageFields.fingerprint(snapshot.lines, snapshot.hiddenLines)
        val active = visitsByWindow[key]
        if (active != null && nowMs - active.startedAtMs <= VISIT_WINDOW_MS) {
            if (meaningful(fingerprint) &&
                fingerprint != active.fingerprint &&
                nowMs - active.lastEnqueueMs >= ENRICH_INTERVAL_MS
            ) {
                active.fingerprint = fingerprint
                active.lastEnqueueMs = nowMs
                return ClaimOutcome(ClaimKind.ENRICHMENT, active.visitId)
            }
            return ClaimOutcome(ClaimKind.DUPLICATE, active.visitId)
        }

        val signature = signatureOf(snapshot)
        val previous = lastSeen[signature]
        if (previous != null && nowMs - previous < DUPLICATE_WINDOW_MS) {
            return ClaimOutcome(ClaimKind.DUPLICATE)
        }
        lastSeen[signature] = nowMs

        val visit = Visit(
            visitId = UUID.randomUUID().toString(),
            packageName = snapshot.packageName,
            windowId = snapshot.windowId,
            activity = snapshot.activity,
            fingerprint = fingerprint,
            lastEnqueueMs = nowMs,
            startedAtMs = nowMs,
        )
        visitsByWindow[key] = visit
        visitsByPackage[snapshot.packageName] = visit
        ClaimOutcome(ClaimKind.NEW, visit.visitId)
    }

    /** 这个窗口是不是一次还没结束的页面停留：内容变化时值得再读一次。 */
    fun hasActiveVisit(
        windowId: Int,
        activity: String,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean = synchronized(visitsByWindow) {
        val visit = visitsByWindow[windowKey(windowId, activity)] ?: return false
        nowMs - visit.startedAtMs <= VISIT_WINDOW_MS
    }

    /** 最近一次已接受的结果页是否还在有效期内：详情页要靠它挂靠。 */
    fun hasActiveVisitForPackage(
        packageName: String,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean = synchronized(visitsByWindow) {
        recentVisit(packageName, nowMs, VISIT_WINDOW_MS) != null
    }

    /**
     * 详情页去重：同一份字段指纹 10 分钟内只补一次；展开后指纹变化时
     * 还能再补一次。返回它应当挂靠的 visitId；没有最近结果页或已补过时返回 null。
     */
    fun claimDetail(
        snapshot: PageSnapshot,
        nowMs: Long = System.currentTimeMillis(),
    ): String? = synchronized(visitsByWindow) {
        val visit = recentVisit(snapshot.packageName, nowMs, DETAIL_WINDOW_MS)
            ?: return null
        val fingerprint = PageFields.fingerprint(snapshot.lines, snapshot.hiddenLines)
        if (!meaningful(fingerprint)) return null
        val signature = "${snapshot.packageName}|detail|$fingerprint"
        val previous = lastSeen[signature]
        if (previous != null && nowMs - previous < DUPLICATE_WINDOW_MS) return null
        lastSeen[signature] = nowMs
        visit.visitId
    }

    fun signatureOf(snapshot: PageSnapshot): String {
        val identity = PageFields.orderId(snapshot.lines + snapshot.hiddenLines)
            ?.let { "order:$it" }
            ?: "window:${snapshot.windowId}:${snapshot.activity}"
        return listOf(snapshot.packageName, identity).joinToString("|")
    }

    /** 详情页入队后记住这个窗口，后续内容变化（展开更多）还能再补一次。 */
    fun markDetailWindow(
        windowId: Int,
        activity: String,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        synchronized(visitsByWindow) {
            detailWindows[windowKey(windowId, activity)] = nowMs
        }
    }

    fun hasActiveDetailWindow(
        windowId: Int,
        activity: String,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean = synchronized(visitsByWindow) {
        val seenAt = detailWindows[windowKey(windowId, activity)] ?: return false
        nowMs - seenAt <= DETAIL_WINDOW_MS
    }

    private fun recentVisit(
        packageName: String,
        nowMs: Long,
        windowMs: Long,
    ): Visit? {
        val visit = visitsByPackage[packageName] ?: return null
        if (nowMs - visit.startedAtMs > windowMs) return null
        return visit
    }

    private fun prune(nowMs: Long) {
        visitsByWindow.entries.removeAll {
            nowMs - it.value.startedAtMs > VISIT_WINDOW_MS
        }
        visitsByPackage.entries.removeAll {
            nowMs - it.value.startedAtMs > VISIT_WINDOW_MS
        }
        detailWindows.entries.removeAll {
            nowMs - it.value > DETAIL_WINDOW_MS
        }
    }

    /** 只有真的读到字段才算「有新信息」；收起页面时指纹退回空值，不触发补充。 */
    private fun meaningful(fingerprint: String): Boolean =
        fingerprint.split('|').any { it.isNotBlank() }

    private fun windowKey(windowId: Int, activity: String): String =
        "$windowId|$activity"
}
