package online.jjji.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent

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

object PaymentMethodWatcher {
    fun onEvent(service: AccessibilityService, event: AccessibilityEvent) {
        if (!PrivacyGate.pageRead(service)) return
        val packageName = event.packageName?.toString().orEmpty()
        if (!PageGateWords.acceptsPackage(packageName)) return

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
}
