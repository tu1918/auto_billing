package online.jjji.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityNodeInfo

/** 一次页面读取的结果。只有文字，没有像素。 */
final class PageSnapshot(
    val lines: List<String>,
    val hiddenLines: List<String>,
    val editable: Boolean,
    val truncated: Boolean,
    val truncatedBy: String?,
    val hiddenTruncated: Boolean,
    val packageName: String,
    val activity: String,
    val windowId: Int,
    val nodes: Int,
)

/**
 * 从目标窗口的 root 做有界 BFS。预算固定：宁可整页丢弃，
 * 也不把半棵树的文本放进队列，避免把截断页面解析成错金额。
 */
object PageProbe {
    private const val MAX_NODES = 600
    private const val MAX_DEPTH = 80
    private const val MAX_CHARS = 16_000
    private const val MAX_HIDDEN_CHARS = 8_000
    private const val MAX_HIDDEN_LINES = 160
    private const val MAX_CHILDREN = 160

    @Suppress("DEPRECATION")
    fun read(service: AccessibilityService, windowId: Int): PageSnapshot? {
        val root = rootOf(service, windowId) ?: return null
        val packageName = root.packageName?.toString().orEmpty()
        if (packageName.isEmpty()) {
            root.recycle()
            return null
        }

        val activity = PageWindowTracker.activityOf(windowId)
        val lines = mutableListOf<String>()
        val hiddenLines = mutableListOf<String>()
        val queue = ArrayDeque<Pair<AccessibilityNodeInfo, Int>>()
        val visited = mutableListOf<AccessibilityNodeInfo>()
        var chars = 0
        var hiddenChars = 0
        var nodes = 0
        var editable = false
        var truncated = false
        var truncatedBy: String? = null
        var hiddenTruncated = false

        try {
            queue.addLast(root to 0)
            visited.add(root)
            while (queue.isNotEmpty()) {
                if (nodes >= MAX_NODES) {
                    truncated = true
                    truncatedBy = "nodes"
                    break
                }
                val (node, depth) = queue.removeFirst()
                nodes++
                if (depth > MAX_DEPTH) {
                    truncated = true
                    truncatedBy = "depth"
                    break
                }
                if (node.isEditable || node.isPassword) {
                    editable = true
                    break
                }

                if (node.isVisibleToUser) {
                    for (text in visibleTextsOf(node)) {
                        if (chars + text.length > MAX_CHARS) {
                            truncated = true
                            truncatedBy = "chars"
                            break
                        }
                        lines.add(text)
                        chars += text.length
                    }
                    if (truncated) break
                } else if (!hiddenTruncated) {
                    // 折叠、被遮挡、滚动区外的节点仍可能带着订单号。它们只
                    // 进入 hiddenLines，Dart 侧只用这些文字补标识字段。
                    for (text in visibleTextsOf(node)) {
                        if (hiddenChars + text.length > MAX_HIDDEN_CHARS ||
                            hiddenLines.size >= MAX_HIDDEN_LINES
                        ) {
                            hiddenTruncated = true
                            break
                        }
                        if (text !in hiddenLines) {
                            hiddenLines.add(text)
                            hiddenChars += text.length
                        }
                    }
                }

                val childCount = node.childCount
                if (childCount > MAX_CHILDREN) {
                    truncated = true
                    truncatedBy = "children"
                    break
                }
                for (index in 0 until childCount) {
                    if (visited.size >= MAX_NODES) {
                        truncated = true
                        truncatedBy = "nodes"
                        break
                    }
                    val child = try {
                        node.getChild(index)
                    } catch (_: Exception) {
                        null
                    } ?: continue
                    visited.add(child)
                    queue.addLast(child to depth + 1)
                }
                if (truncated) break
            }
        } finally {
            for (node in visited) {
                try {
                    node.recycle()
                } catch (_: Exception) {
                }
            }
        }

        val visible = lines.toSet()
        return PageSnapshot(
            lines = lines,
            hiddenLines = hiddenLines.filter { it !in visible }.take(MAX_HIDDEN_LINES),
            editable = editable,
            truncated = truncated,
            truncatedBy = truncatedBy,
            hiddenTruncated = hiddenTruncated,
            packageName = packageName,
            activity = activity,
            windowId = windowId,
            nodes = nodes,
        )
    }

    @Suppress("DEPRECATION")
    private fun rootOf(service: AccessibilityService, windowId: Int): AccessibilityNodeInfo? {
        service.windows.firstOrNull { window -> window.id == windowId }?.root?.let { return it }
        val active = service.rootInActiveWindow ?: return null
        if (active.windowId == windowId) return active
        active.recycle()
        return null
    }

    private fun visibleTextsOf(node: AccessibilityNodeInfo): List<String> {
        val texts = mutableListOf<String>()
        val text = node.text?.toString()?.trim().orEmpty()
        if (text.isNotEmpty()) texts.add(text)
        val description = node.contentDescription?.toString()?.trim().orEmpty()
        if (description.isNotEmpty() && description != text) texts.add(description)
        return texts
    }
}
