package com.tuxjie.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * 微信 / 支付宝支付结果页来源。只读无障碍节点上的可见文字，不读输入框；
 * 空树页截图 OCR 需要用户单独开启，图片不落盘。页面是否值得入队由
 * [PageGate] 粗筛，语义解析留给 Dart。
 */
object PageWatcher : BillingWatcher {
    override val id = "page"

    private const val MAX_ATTEMPTS = 6
    private const val RETRY_DELAY_MS = 120L

    /** 截图落在转场帧上会读到 0 行；补读的次数与间隔。 */
    private const val MAX_OCR_RETRIES = 2
    private const val OCR_RETRY_DELAY_MS = 1200L

    /** 页面渲染是异步的：第一次读不到成功词时重试几次，而不是持续轮询。 */
    private val retryableReasons = setOf(
        PageGate.REASON_SUCCESS_WORD,
        PageGate.REASON_CURRENCY,
    )

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** conflated：事件风暴里只保留最后一次页面状态，不排队补读旧页面。 */
    private val signals = Channel<Unit>(Channel.CONFLATED)

    @Volatile
    private var target: Target? = null

    init {
        scope.launch {
            while (true) {
                signals.receive()
                val service = target?.service
                try {
                    checkOnce()
                } catch (error: Exception) {
                    if (service != null) {
                        CaptureLog.log(
                            service,
                            "error",
                            "capture.page_check_failed",
                            mapOf("error" to error.message),
                        )
                    }
                }
            }
        }
    }

    /** 内容变化很频繁，同一窗口两次整页读取之间至少隔这么久。 */
    private const val CONTENT_READ_INTERVAL_MS = 500L

    private val lastReadAt = HashMap<Int, Long>()

    /** 微信转账结果页（UIPageFragmentActivity）没有独立 Activity，靠最近一次
     *  RemittanceUI 判断；窗口取 2 分钟，避免把普通网页也送去截图。 */
    private const val WECHAT_RESULT_WINDOW_MS = 120_000L

    @Volatile
    private var lastWechatRemittanceAt = 0L

    fun onEvent(service: AccessibilityService, event: AccessibilityEvent) {
        if (!PrivacyGate.pageRead(service)) return
        val packageName = event.packageName?.toString().orEmpty()
        if (!PageGateWords.acceptsPackage(packageName)) return

        PageWindowTracker.onEvent(service, event)

        when (event.eventType) {
            // 结果页首次出现时内容往往还没渲染完，和内容变化事件一样走有界重试：
            // 有的页面切过来之后才渲染「支付成功」，后续内容变化事件可能只带金额。
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ->
                requestCheck(service, windowIdOf(service, event))

            // 内容变化很频繁。只有页面已经读过（用户可能刚点了「展开」）、
            // 详情页还在补充、或事件自带成功词时，才值得再读整棵节点树。
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED -> {
                val windowId = windowIdOf(service, event)
                if (windowId < 0) return
                val activity = PageWindowTracker.activityOf(windowId)
                val readingVisit = PageClaim.hasActiveVisit(windowId, activity)
                val readingDetail = PageClaim.hasActiveDetailWindow(windowId, activity)
                if (!readingVisit &&
                    !readingDetail &&
                    !PageGate.looksRelevant(eventText(event))
                ) {
                    return
                }
                if (!allowContentRead(windowId)) return
                requestCheck(service, windowId)
            }

            else -> Unit
        }
    }

    private fun allowContentRead(windowId: Int): Boolean =
        synchronized(lastReadAt) {
            val now = System.currentTimeMillis()
            val previous = lastReadAt[windowId]
            if (previous != null && now - previous < CONTENT_READ_INTERVAL_MS) {
                return false
            }
            lastReadAt[windowId] = now
            true
        }

    override fun status(context: Context): Map<String, Any?> {
        val permissionGranted = DeviceHealthBridge.accessibilityEnabled(context)
        return mapOf(
            "running" to PaymentPageCaptureService.connected,
            "permissionGranted" to permissionGranted,
            "pending" to CaptureStore.pendingCount(context, id),
        )
    }

    override fun requestPermission(context: Context) {
        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (error: Exception) {
            CaptureLog.log(
                context,
                "error",
                "capture.open_accessibility_settings_failed",
                mapOf("error" to error.message),
            )
            try {
                context.startActivity(
                    Intent(Settings.ACTION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            } catch (_: Exception) {
            }
        }
    }

    override fun stop(context: Context) {
        target = null
        signals.tryReceive()
    }

    override fun enqueue(
        context: Context,
        kind: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?>,
    ) {
        CaptureStore.enqueue(
            context = context,
            queue = id,
            source = kind,
            payload = payload,
            occurredAtMs = occurredAtMs,
            meta = meta,
        )
    }

    /**
     * 手动识别（悬浮球 / 快捷指令）送来的整页文字：只用来取解压码，
     * 带 `passwordPage=true`，Dart 侧取完码不写流水。
     */
    fun enqueuePasswordPage(context: Context, packageName: String, lines: List<String>) {
        enqueue(
            context = context,
            kind = when (packageName) {
                WECHAT_PACKAGE -> "wechatPage"
                ALIPAY_PACKAGE -> "alipayPage"
                else -> "page"
            },
            payload = lines.joinToString("\n"),
            occurredAtMs = System.currentTimeMillis(),
            meta = mapOf("package" to packageName, "passwordPage" to "true"),
        )
    }

    private fun requestCheck(service: AccessibilityService, windowId: Int) {
        if (windowId < 0) return
        target = Target(service, windowId)
        signals.trySend(Unit)
    }

    /** 事件自带 windowId 时直接用；否则退回 source 节点或当前活动窗口的 windowId。 */
    @Suppress("DEPRECATION")
    private fun windowIdOf(service: AccessibilityService, event: AccessibilityEvent): Int {
        if (event.windowId >= 0) return event.windowId

        val source = event.source
        if (source != null) {
            try {
                if (source.windowId >= 0) return source.windowId
            } finally {
                source.recycle()
            }
        }

        val active = service.rootInActiveWindow ?: return -1
        try {
            return active.windowId
        } finally {
            active.recycle()
        }
    }

    private suspend fun checkOnce() {
        val current = target ?: return
        var attempt = 0
        while (attempt < MAX_ATTEMPTS) {
            if (target !== current) return

            val snapshot = try {
                PageProbe.read(current.service, current.windowId)
            } catch (error: Exception) {
                CaptureLog.log(
                    current.service,
                    "error",
                    "capture.page_read_failed",
                    mapOf("error" to error.message),
                )
                return
            } ?: return

            // 空树页重试也读不到新文字，直接走截图 OCR，省掉 6 次等待。
            if (!snapshot.editable &&
                snapshot.nodes <= 1 &&
                requestOcr(current.service, snapshot)
            ) {
                return
            }

            val hasRecentVisit =
                PageClaim.hasActiveVisitForPackage(snapshot.packageName)
            val detailPage = PageGate.isDetailActivity(snapshot) ||
                (
                    hasRecentVisit &&
                        PageGate.hasDetailTitle(snapshot) &&
                        !PageGate.hasResultActions(snapshot)
                    )
            if (detailPage) {
                val reason = PageGate.detailRejectReason(
                    snapshot,
                    hasRecentVisit,
                )
                if (reason == null) {
                    val visitId = PageClaim.claimDetail(snapshot) ?: return
                    PageClaim.markDetailWindow(snapshot.windowId, snapshot.activity)
                    enqueueSnapshot(
                        current.service,
                        snapshot,
                        visitId = visitId,
                        enrichment = true,
                        detail = true,
                    )
                    return
                }
                if (reason == PageGate.REASON_DETAIL_NO_FIELDS &&
                    attempt < MAX_ATTEMPTS - 1
                ) {
                    attempt++
                    delay(RETRY_DELAY_MS)
                    continue
                }
                logRejected(current.service, snapshot, reason)
                return
            }

            val reason = PageGate.rejectReason(snapshot)
            if (reason == null) {
                val claim = PageClaim.claim(snapshot)
                when (claim.kind) {
                    ClaimKind.NEW -> enqueueSnapshot(
                        current.service,
                        snapshot,
                        visitId = claim.visitId,
                        enrichment = false,
                        detail = false,
                    )
                    ClaimKind.ENRICHMENT -> enqueueSnapshot(
                        current.service,
                        snapshot,
                        visitId = claim.visitId,
                        enrichment = true,
                        detail = false,
                    )
                    ClaimKind.DUPLICATE -> Unit
                }
                return
            }
            if (reason !in retryableReasons || attempt == MAX_ATTEMPTS - 1) {
                logRejected(current.service, snapshot, reason)
                return
            }
            attempt++
            delay(RETRY_DELAY_MS)
        }
    }

    private fun enqueueSnapshot(
        service: AccessibilityService,
        snapshot: PageSnapshot,
        visitId: String?,
        enrichment: Boolean,
        detail: Boolean,
        ocr: Boolean = false,
    ) {
        val hidden = sanitizeHidden(snapshot.hiddenLines)
        // 页面类型由传输层判定：Dart 不再用包名/Activity 推断页面类型。
        val pageKind = when {
            detail -> "detail"
            snapshot.activity.contains(".remittance.") ||
                snapshot.activity.contains(".luckymoney.") -> "transferDetail"
            else -> "result"
        }
        enqueue(
            context = service,
            kind = when (snapshot.packageName) {
                WECHAT_PACKAGE -> "wechatPage"
                ALIPAY_PACKAGE -> "alipayPage"
                else -> "page"
            },
            payload = snapshot.lines.joinToString("\n"),
            occurredAtMs = System.currentTimeMillis(),
            meta = mapOf(
                "package" to snapshot.packageName,
                "activity" to snapshot.activity,
                "windowId" to snapshot.windowId.toString(),
                "orderId" to PageFields.orderId(snapshot.lines + hidden),
                "truncated" to snapshot.truncated.toString(),
                "hidden" to hidden.joinToString("\n").takeIf { it.isNotEmpty() },
                "hiddenTruncated" to snapshot.hiddenTruncated.toString(),
                "visitId" to visitId,
                "pageKind" to pageKind,
                "enrichment" to enrichment.toString(),
                "ocr" to "true".takeIf { ocr },
            ),
        )
    }

    /** 不可见节点只用于补标识字段；密码、验证码一类的内容不落盘。 */
    private fun sanitizeHidden(lines: List<String>): List<String> {
        if (lines.isEmpty()) return emptyList()
        val privacy = PageGateWords.current?.privacy ?: emptyList()
        return lines.asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .filter { line -> privacy.none { line.contains(it) } }
            .distinct()
            .take(160)
            .toList()
    }

    /** 拒绝原因只记元数据；空树页对已登记的 Activity 走截图 OCR。 */
    private fun logRejected(
        service: AccessibilityService,
        snapshot: PageSnapshot,
        reason: String,
    ) {
        PageSample.record(service, snapshot, reason)
        if (snapshot.nodes <= 1) requestOcr(service, snapshot)
        CaptureLog.log(
            service,
            "debug",
            "capture.page_rejected",
            mapOf(
                "package" to snapshot.packageName,
                "activity" to snapshot.activity,
                "reason" to reason,
                "nodes" to snapshot.nodes,
                "truncated" to snapshot.truncated,
                "truncatedBy" to snapshot.truncatedBy,
            ),
        )
    }

    /** 只有 Dart 注入过 `ocr` 规则的 Activity 才截图；返回是否已交给 OCR。 */
    private fun requestOcr(
        service: AccessibilityService,
        snapshot: PageSnapshot,
        attempt: Int = 0,
    ): Boolean {
        if (!PrivacyGate.pageOcr(service)) return false
        val source = PageGateWords.current?.sourceOf(snapshot.packageName) ?: return false
        val now = System.currentTimeMillis()
        val isWechat = snapshot.packageName == "com.tencent.mm"
        if (isWechat && snapshot.activity.contains(".remittance.")) {
            lastWechatRemittanceAt = now
        }
        // 转账成功页和普通网页共用 UIPageFragmentActivity，只在刚看过转账页的
        // 时间窗内放行 OCR；识别文本还要过 PageGate 的成功词闸门才会入队。
        val transferResult =
            isWechat &&
                snapshot.activity.contains("UIPageFragmentActivity") &&
                now - lastWechatRemittanceAt <= WECHAT_RESULT_WINDOW_MS
        // 适配文件声明的 OCR Activity（如小程序容器）：识别结果还要过粗筛。
        val gated = source.gatedOcrMatch(snapshot.activity)
        if (!source.ocrMatch(snapshot.activity) && !gated && !transferResult) {
            return false
        }
        PageOcr.recognize(
            service,
            snapshot.windowId,
            snapshot.activity,
            retry = attempt > 0,
        ) { lines, error ->
            onOcrLines(
                service,
                snapshot,
                lines,
                error,
                attempt,
                gated,
            )
        }
        return true
    }

    private fun onOcrLines(
        service: AccessibilityService,
        snapshot: PageSnapshot,
        rawLines: List<String>,
        error: String?,
        attempt: Int,
        gated: Boolean,
    ) {
        val activity = snapshot.activity
        if (error != null) {
            CaptureLog.log(
                service,
                "info",
                "capture.page_ocr",
                mapOf("activity" to activity, "ok" to false, "error" to error),
            )
            return
        }

        val privacy = PageGateWords.current?.privacy ?: emptyList()
        val lines = rawLines.asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .filter { line -> privacy.none { line.contains(it) } }
            .distinct()
            .take(200)
            .toList()
        // 空的或没有数字的截图不当成账单页，避免把聊天、菜单文字写进队列。
        if (lines.size < 2 || lines.none { line -> line.any { it.isDigit() } }) {
            CaptureLog.log(
                service,
                "info",
                "capture.page_ocr",
                mapOf(
                    "activity" to activity,
                    "ok" to true,
                    "used" to false,
                    "lines" to lines.size,
                    "attempt" to attempt,
                ),
            )
            // 页面刚打开时截图可能落在转场帧上（全黑、0 行）。过一会儿再读一次，
            // 否则这一页就整页漏采，只能等用户再点一下触发新的窗口事件。
            if (attempt < MAX_OCR_RETRIES) {
                Handler(Looper.getMainLooper()).postDelayed(
                    { requestOcr(service, snapshot, attempt + 1) },
                    OCR_RETRY_DELAY_MS,
                )
            }
            return
        }

        val ocrSnapshot = PageSnapshot(
            lines = lines,
            hiddenLines = emptyList(),
            editable = false,
            truncated = false,
            truncatedBy = null,
            hiddenTruncated = false,
            packageName = snapshot.packageName,
            activity = activity,
            windowId = snapshot.windowId,
            nodes = lines.size,
        )
        // 适配文件声明的 OCR 页要像普通结果页一样先过粗筛：页面上没有成功词
        // 就不入队，避免把同一容器里的其它页面文字写进账本。
        if (gated) {
            val reason = PageGate.rejectReason(ocrSnapshot)
            if (reason != null) {
                CaptureLog.log(
                    service,
                    "info",
                    "capture.page_ocr",
                    mapOf(
                        "activity" to activity,
                        "ok" to true,
                        "used" to false,
                        "gated" to reason,
                        "lines" to lines.size,
                        "attempt" to attempt,
                    ),
                )
                if (attempt < MAX_OCR_RETRIES) {
                    Handler(Looper.getMainLooper()).postDelayed(
                        { requestOcr(service, snapshot, attempt + 1) },
                        OCR_RETRY_DELAY_MS,
                    )
                }
                return
            }
        }
        val claim = PageClaim.claim(ocrSnapshot)
        if (claim.kind != ClaimKind.NEW) {
            CaptureLog.log(
                service,
                "info",
                "capture.page_ocr",
                mapOf(
                    "activity" to activity,
                    "ok" to true,
                    "used" to false,
                    "lines" to lines.size,
                    "claim" to claim.kind.name,
                ),
            )
            return
        }

        CaptureLog.log(
            service,
            "info",
            "capture.page_ocr",
            mapOf(
                "activity" to activity,
                "ok" to true,
                "used" to true,
                "lines" to lines.size,
                "chars" to lines.sumOf { it.length },
                "visitId" to claim.visitId,
            ),
        )
        enqueueSnapshot(
            service,
            ocrSnapshot,
            visitId = claim.visitId,
            enrichment = false,
            detail = false,
            ocr = true,
        )
    }

    private fun eventText(event: AccessibilityEvent): String {
        val builder = StringBuilder()
        event.text.forEach { text -> builder.append(text).append('\n') }
        event.contentDescription?.let { builder.append(it) }
        return builder.toString()
    }

    private final class Target(
        val service: AccessibilityService,
        val windowId: Int,
    )
}
