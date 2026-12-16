package online.jjji.flowledger.capture

import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * 原生侧的隐私门禁。
 *
 * Dart 在用户同意、撤回或切换页面能力时覆盖 `files/privacy_consent.json`。
 * 服务可能先于 Flutter 启动，所以每个入口都要在读取内容之前检查这里：
 * 未同意时通知、短信、页面一律不读；页面文字与截图 OCR 还要各自的开关。
 */
object PrivacyGate {
    private const val FILE_NAME = "privacy_consent.json"

    private data class State(
        val granted: Boolean,
        val pageRead: Boolean,
        val pageOcr: Boolean,
        val captureMissedNotify: Boolean,
    )

    private data class Cached(val modified: Long, val state: State)

    @Volatile
    private var cached: Cached? = null

    fun granted(context: Context): Boolean = state(context).granted

    fun pageRead(context: Context): Boolean = state(context).let {
        it.granted && it.pageRead
    }

    fun pageOcr(context: Context): Boolean = state(context).let {
        it.granted && it.pageRead && it.pageOcr
    }

    /** 用户主动分享截图识别失败时的系统通知开关；旧镜像缺字段时默认开启。 */
    fun captureMissedNotify(context: Context): Boolean =
        state(context).let { it.granted && it.captureMissedNotify }

    private fun state(context: Context): State {
        val file = File(context.filesDir, FILE_NAME)
        val modified = if (file.exists()) file.lastModified() else -1L
        val current = cached
        if (current != null && current.modified == modified) return current.state

        val state = try {
            if (modified < 0) {
                State(
                    granted = false,
                    pageRead = false,
                    pageOcr = false,
                    captureMissedNotify = false,
                )
            } else {
                val json = JSONObject(file.readText())
                State(
                    granted = json.optBoolean("granted", false) &&
                        json.optString("policyVersion").isNotEmpty(),
                    pageRead = json.optBoolean("pageRead", false),
                    pageOcr = json.optBoolean("pageOcr", false),
                    captureMissedNotify = json.optBoolean(
                        "captureMissedNotify",
                        true,
                    ),
                )
            }
        } catch (_: Exception) {
            State(
                granted = false,
                pageRead = false,
                pageOcr = false,
                captureMissedNotify = false,
            )
        }
        cached = Cached(modified, state)
        return state
    }
}
