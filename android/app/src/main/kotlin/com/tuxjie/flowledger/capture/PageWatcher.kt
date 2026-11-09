package com.tuxjie.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * 微信 / 支付宝支付结果页来源。只读无障碍节点上的可见文字，不截图、不读输入框；
 * 页面是否值得入队由 [PageGate] 粗筛，语义解析留给 Dart。
 */
object PageWatcher : BillingWatcher {
    override val id = "page"

    private const val MAX_ATTEMPTS = 6
    private const val RETRY_DELAY_MS = 120L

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

    fun onEvent(service: AccessibilityService, event: AccessibilityEvent) {
        val packageName = event.packageName?.toString().orEmpty()
        if (packageName !in PAGE_PACKAGES) return

        PageWindowTracker.onEvent(service, event)

        when (event.eventType) {
            // 结果页首次出现时内容还没渲染完，先读一次；读不到就交给后续内容变化事件。
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ->
                requestCheck(service, windowIdOf(service, event), retry = false)

            // 内容变化很频繁，只有事件自带的文本出现成功词时才值得读整棵节点树。
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED -> {
                if (!PageGate.looksRelevant(eventText(event))) return
                requestCheck(service, windowIdOf(service, event), retry = true)
            }

            else -> Unit
        }
    }

    override fun status(context: Context): Map<String, Any?> {
        val permissionGranted = accessibilityEnabled(context)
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

    private fun requestCheck(service: AccessibilityService, windowId: Int, retry: Boolean) {
        if (windowId < 0) return
        target = Target(service, windowId, retry)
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
        val attempts = if (current.retry) MAX_ATTEMPTS else 1
        var attempt = 0
        while (attempt < attempts) {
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

            val reason = PageGate.rejectReason(snapshot)
            if (reason == null) {
                enqueueSnapshot(current.service, snapshot)
                return
            }
            if (!current.retry || reason !in retryableReasons || attempt == attempts - 1) {
                logRejected(current.service, snapshot, reason)
                return
            }
            attempt++
            delay(RETRY_DELAY_MS)
        }
    }

    private fun enqueueSnapshot(service: AccessibilityService, snapshot: PageSnapshot) {
        if (!PageClaim.claim(snapshot)) return

        enqueue(
            context = service,
            kind = if (snapshot.packageName == WECHAT_PACKAGE) "wechatPage" else "alipayPage",
            payload = snapshot.lines.joinToString("\n"),
            occurredAtMs = System.currentTimeMillis(),
            meta = mapOf(
                "package" to snapshot.packageName,
                "activity" to snapshot.activity,
                "windowId" to snapshot.windowId.toString(),
                "orderId" to extractOrderId(snapshot.lines),
                "truncated" to snapshot.truncated.toString(),
            ),
        )
    }

    /** 拒绝只记元数据，不写正文：被拒的页面可能是密码页或别的聊天窗口。 */
    private fun logRejected(context: Context, snapshot: PageSnapshot, reason: String) {
        CaptureLog.log(
            context,
            "debug",
            "capture.page_rejected",
            mapOf(
                "package" to snapshot.packageName,
                "activity" to snapshot.activity,
                "reason" to reason,
                "nodes" to snapshot.nodes,
                "truncated" to snapshot.truncated,
            ),
        )
    }

    private fun eventText(event: AccessibilityEvent): String {
        val builder = StringBuilder()
        event.text.forEach { text -> builder.append(text).append('\n') }
        event.contentDescription?.let { builder.append(it) }
        return builder.toString()
    }

    private fun extractOrderId(lines: List<String>): String? {
        for (line in lines) {
            for (label in ORDER_LABELS) {
                val at = line.indexOf(label)
                if (at < 0) continue
                val rest = line.substring(at + label.length)
                    .replaceFirst(LABEL_SEPARATOR, "")
                val value = ORDER_VALUE.find(rest)?.value
                if (value != null) return value
            }
        }
        return null
    }

    private fun accessibilityEnabled(context: Context): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            "enabled_accessibility_services",
        ) ?: return false
        val expected = ComponentName(context, PaymentPageCaptureService::class.java)
        return enabled
            .split(':')
            .mapNotNull { ComponentName.unflattenFromString(it) }
            .any { it == expected }
    }

    private final class Target(
        val service: AccessibilityService,
        val windowId: Int,
        /** true：页面还在渲染，允许 6 次重试；false：窗口切换触发的一次性读取。 */
        val retry: Boolean,
    )

    private val ORDER_LABELS = listOf("交易单号", "订单号", "商户单号")
    private val ORDER_VALUE = Regex("[A-Za-z0-9][A-Za-z0-9_-]*")
    private val LABEL_SEPARATOR = Regex("^[\\s:：·•]+")
}
