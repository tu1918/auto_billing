package online.jjji.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import java.util.concurrent.ConcurrentHashMap

/**
 * windowId → Activity 的短期记忆。无障碍事件只带当前窗口的类名，
 * 窗口切换时记一次，读取页面时再回查；窗口被系统移除时一并清掉。
 */
object PageWindowTracker {
    private val activities = ConcurrentHashMap<Int, String>()

    fun activityOf(windowId: Int): String = activities[windowId].orEmpty()

    fun onEvent(service: AccessibilityService, event: AccessibilityEvent) {
        val packageName = event.packageName?.toString().orEmpty()
        if (!PageGateWords.acceptsPackage(packageName)) return

        when (event.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                val activity = event.className?.toString().orEmpty()
                if (event.windowId >= 0 && activity.isNotEmpty()) {
                    activities[event.windowId] = activity
                }
            }

            AccessibilityEvent.TYPE_WINDOWS_CHANGED -> {
                val changes = event.windowChanges
                if (changes and AccessibilityEvent.WINDOWS_CHANGE_REMOVED == 0) return
                val alive = service.windows.map { window -> window.id }.toSet()
                for (windowId in activities.keys.toList()) {
                    if (windowId !in alive) activities.remove(windowId)
                }
            }
        }
    }
}
