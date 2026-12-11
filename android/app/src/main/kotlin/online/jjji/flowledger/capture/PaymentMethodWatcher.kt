package online.jjji.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * 付款方式切换只在点击事件里稳定可见。这里只做通用粗筛，
 * 具体是微信还是支付宝由 Dart 侧 recognizer 判断。
 */
object PaymentMethodClickGate {
    private val privacyWords = listOf("密码", "验证码")
    private val methodWords = listOf(
        "付款方式",
        "支付方式",
        "储蓄卡",
        "信用卡",
        "银行卡",
        "花呗",
        "余额宝",
        "零钱通",
        "零钱",
        "账户余额",
        "支付宝余额",
        "支付宝小荷包",
    )
    private val bankWord = Regex("银行")

    fun accepts(eventType: Int, lines: List<String>): Boolean {
        if (eventType != AccessibilityEvent.TYPE_VIEW_CLICKED) return false
        val text = lines
            .asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .joinToString("\n")
        if (text.isEmpty()) return false
        if (privacyWords.any(text::contains)) return false
        return methodWords.any(text::contains) || bankWord.containsMatchIn(text)
    }
}

/**
 * 收银台页面的粗筛：进入支付页时默认选中的付款方式可能没有点击事件，
 * 需要整页读一次。要求同时出现付款方式标签和收银台要素，避免把
 * 账户设置、钱包首页里的「付款方式」误当成一次支付选择。
 */
object PaymentMethodPageGate {
    /** 收银台上的账户行。整页读取时这才是最可靠的判定依据。 */
    private val accountLine = Regex(
        "银行.*(储蓄卡|信用卡|银行卡)" +
            "|(储蓄卡|信用卡|银行卡)\\(\\d{4}\\)" +
            "|^(零钱通|零钱|余额宝|花呗|支付宝余额|账户余额|支付宝小荷包)$",
    )

    /** 收银台才会出现的动作词，用来区分「账户设置」和一次真实支付。 */
    private val cashierWords = listOf(
        "优先使用此方式",
        "更改付款方式",
        "极速付款",
        "立即支付",
        "确认支付",
        "立即付款",
        "确认付款",
        "立即转账",
        "确认转账",
        "收银台",
        "订单金额",
        "支付金额",
        "付款金额",
        "合计",
    )
    private val amount = Regex("[¥￥]\\s*\\d|\\d+(?:\\.\\d{1,2})?\\s*元")

    fun accepts(lines: List<String>): Boolean {
        val text = normalize(lines)
        if (text.isEmpty()) return false
        // 触发点：页面已经出现支付动作（准备支付 / 进入快捷支付），
        // 再配合金额或账户行。具体是哪个账户交给 Dart 用账户名贪婪匹配。
        if (!cashierWords.any(text::contains)) return false
        return amount.containsMatchIn(text) ||
            lines.any { accountLine.containsMatchIn(it.trim()) }
    }

    /** 页面上出现了付款方式相关文字，但可能还缺收银台要素。 */
    fun looksLikeCandidate(lines: List<String>): Boolean {
        val text = normalize(lines)
        return lines.any { accountLine.containsMatchIn(it.trim()) } ||
            text.contains("付款方式") ||
            text.contains("支付方式")
    }

    private fun normalize(lines: List<String>): String = lines
        .asSequence()
        .map { it.trim() }
        .filter { it.isNotEmpty() }
        .joinToString("\n")
}

object PaymentMethodWatcher {
    private const val MAX_PAGE_READS = 3
    private const val PAGE_READ_FIRST_DELAY_MS = 150L
    private const val PAGE_READ_RETRY_DELAY_MS = 400L

    /** 同一窗口的整页读取结果在短时间内复用，避免每次窗口变化都重复入队。 */
    private const val PAGE_ENQUEUE_COOLDOWN_MS = 30_000L

    /** 内容变化很频繁，同一窗口两次整页读取之间至少隔这么久。 */
    private const val CONTENT_READ_INTERVAL_MS = 1_500L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val lastPageEnqueuedAt = HashMap<Int, Long>()
    private val lastContentReadAt = HashMap<Int, Long>()

    fun onEvent(service: AccessibilityService, event: AccessibilityEvent) {
        if (!PrivacyGate.pageRead(service)) return
        val packageName = event.packageName?.toString().orEmpty()
        if (!PageGateWords.acceptsPackage(packageName)) return

        when (event.eventType) {
            AccessibilityEvent.TYPE_VIEW_CLICKED ->
                onClick(service, event, packageName)
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED,
            AccessibilityEvent.TYPE_WINDOWS_CHANGED ->
                onWindowState(service, event, packageName)
            // 淘宝闪购这类半屏收银台是在同一个 Activity 里弹出的
            // bottom sheet，不一定有窗口状态变化；补齐内容变化。
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED ->
                onContentChanged(service, event, packageName)
        }
    }

    private fun onContentChanged(
        service: AccessibilityService,
        event: AccessibilityEvent,
        packageName: String,
    ) {
        val windowId = windowIdOf(service, event)
        if (windowId < 0) return
        val now = System.currentTimeMillis()
        synchronized(lastContentReadAt) {
            val previous = lastContentReadAt[windowId] ?: 0L
            if (now - previous < CONTENT_READ_INTERVAL_MS) return
            lastContentReadAt[windowId] = now
        }
        onWindowState(service, event, packageName)
    }

    private fun onClick(
        service: AccessibilityService,
        event: AccessibilityEvent,
        packageName: String,
    ) {
        val lines = buildList {
            event.text.forEach { value ->
                value?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let(::add)
            }
            event.contentDescription
                ?.toString()
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?.let(::add)
        }.distinct()
        if (!PaymentMethodClickGate.accepts(event.eventType, lines)) return

        val activity = PageWindowTracker.activityOf(event.windowId)
        PageWatcher.enqueue(
            context = service,
            kind = "paymentMethod",
            payload = lines.joinToString("\n"),
            occurredAtMs = System.currentTimeMillis(),
            meta = mapOf(
                "package" to packageName,
                "activity" to activity,
                "windowId" to event.windowId.toString(),
                "pageKind" to "paymentMethod",
            ),
        )
        CaptureLog.log(
            service,
            "info",
            "capture.payment_method_clicked",
            mapOf(
                "package" to packageName,
                "activity" to activity,
                "lines" to lines.size,
            ),
        )
    }

    private fun onWindowState(
        service: AccessibilityService,
        event: AccessibilityEvent,
        packageName: String,
    ) {
        val windowId = windowIdOf(service, event)
        if (windowId < 0) return
        val activity = PageWindowTracker.activityOf(windowId)
        val lower = activity.lowercase()
        val source = PageGateWords.current?.sourceOf(packageName)
        if (source?.blockedActivityHints?.any { lower.contains(it) } == true) {
            return
        }
        // 微信的聊天、通讯录等页面不会出现收银台信息，整个页面读一次
        // 没有意义；只在小程序支付、转账、钱包相关页面尝试。
        if (packageName == "com.tencent.mm" &&
            listOf(".wallet.", ".remittance.", ".wxpay.", "uipagefragmentactivity")
                .none { lower.contains(it) }
        ) {
            return
        }
        scope.launch {
            readMethodPage(service, packageName, activity, windowId)
        }
    }

    /**
     * 页面渲染是异步的：进入收银台后先等一下再读，读不到付款方式就重试两三次。
     * 密码页 / 可编辑页直接放弃，不做任何截取。
     */
    private suspend fun readMethodPage(
        service: AccessibilityService,
        packageName: String,
        activity: String,
        windowId: Int,
    ) {
        for (attempt in 0 until MAX_PAGE_READS) {
            delay(
                if (attempt == 0) {
                    PAGE_READ_FIRST_DELAY_MS
                } else {
                    PAGE_READ_RETRY_DELAY_MS
                },
            )
            val snapshot = try {
                PageProbe.read(service, windowId)
            } catch (_: Exception) {
                return
            } ?: continue
            if (snapshot.editable || snapshot.nodes <= 1) return
            if (snapshot.packageName != packageName) return

            val privacy = PageGateWords.current?.privacy ?: emptyList()
            val text = snapshot.lines.joinToString("\n")
            if (text.isBlank() || privacy.any(text::contains)) return
            if (!PaymentMethodPageGate.accepts(snapshot.lines)) {
                if (PaymentMethodPageGate.looksLikeCandidate(snapshot.lines)) {
                    CaptureLog.log(
                        service,
                        "info",
                        "capture.payment_method_skipped",
                        mapOf(
                            "package" to packageName,
                            "activity" to activity,
                            "lines" to snapshot.lines.size,
                        ),
                    )
                }
                continue
            }

            val now = System.currentTimeMillis()
            val previous = lastPageEnqueuedAt[windowId] ?: 0L
            if (now - previous < PAGE_ENQUEUE_COOLDOWN_MS) return
            lastPageEnqueuedAt[windowId] = now

            PageWatcher.enqueue(
                context = service,
                kind = "paymentMethod",
                payload = text,
                occurredAtMs = now,
                meta = mapOf(
                    "package" to packageName,
                    "activity" to activity,
                    "windowId" to windowId.toString(),
                    "pageKind" to "paymentMethod",
                ),
            )
            CaptureLog.log(
                service,
                "info",
                "capture.payment_method_page",
                mapOf(
                    "package" to packageName,
                    "activity" to activity,
                    "lines" to snapshot.lines.size,
                ),
            )
            return
        }
    }

    @Suppress("DEPRECATION")
    private fun windowIdOf(
        service: AccessibilityService,
        event: AccessibilityEvent,
    ): Int {
        if (event.windowId >= 0) return event.windowId
        val root = service.rootInActiveWindow ?: return -1
        return try {
            root.windowId
        } finally {
            root.recycle()
        }
    }
}
