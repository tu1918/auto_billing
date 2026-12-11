package online.jjji.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Intent
import android.view.accessibility.AccessibilityEvent

/**
 * 无障碍服务的系统入口。只转发事件，是否读取节点或截图由 [PageWatcher] 与
 * [PrivacyGate] 决定；读节点与截图 OCR 分别需要用户单独开启。
 */
class PaymentPageCaptureService : AccessibilityService() {
    override fun onServiceConnected() {
        super.onServiceConnected()
        CaptureServiceControl.setConnected(CaptureServiceKind.PAGE, true)
        // 服务可能比 Flutter 引擎先起来，词表与悬浮球开关都从落盘副本读回。
        PageGateWords.load(this)
        PasswordBall.load(this)
        // 开关开着、且用户已经同意采集时才立即显示。
        if (PrivacyGate.granted(this)) PasswordBall.show(this)
        val info = serviceInfo ?: return
        info.eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
            AccessibilityEvent.TYPE_WINDOWS_CHANGED or
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED or
            // 付款方式切换只在点击事件里稳定可见；订阅后由
            // PaymentMethodWatcher 在传输层粗筛，不会读取其它点击内容。
            AccessibilityEvent.TYPE_VIEW_CLICKED
        info.feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
        info.flags = info.flags or
            AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or
            AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS
        info.notificationTimeout = 0
        serviceInfo = info
        CaptureLog.log(this, "info", "capture.page_service_connected")
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val incoming = event ?: return
        if (!PrivacyGate.granted(this)) return
        // 悬浮球开关开着就常驻所有界面，与当前前台是谁无关。
        PasswordBall.onWindowEvent(this, incoming)
        try {
            WatcherRegistry.page.onEvent(this, incoming)
            PaymentMethodWatcher.onEvent(this, incoming)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.page_event_failed",
                mapOf("error" to error.message),
            )
        }
    }

    override fun onInterrupt() {
        CaptureLog.log(this, "warning", "capture.page_service_interrupted")
    }

    override fun onUnbind(intent: Intent?): Boolean {
        disconnected()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        disconnected()
        super.onDestroy()
    }

    private fun disconnected() {
        PasswordBall.detach()
        if (!CaptureServiceControl.isConnected(CaptureServiceKind.PAGE)) return
        WatcherRegistry.page.stop(this)
        CaptureServiceControl.setConnected(CaptureServiceKind.PAGE, false)
        CaptureLog.log(this, "warning", "capture.page_service_disconnected")
    }
}
