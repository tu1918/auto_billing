package online.jjji.flowledger.capture

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * 页面识别规则，由 Dart 在启动时注入（flowledger/capture / injectPageWords）。
 * 传输层不再自己维护词表、包名与 Activity 规则：新增页面只改
 * lib/domain/parser/page_rules.dart。
 *
 * 注入前（全新安装、还没打开过 App）没有可用规则，粗筛按「拒收」处理，
 * 宁可晚一点采集，也不放宽条件把聊天、网页正文读进账本。
 */
object PageGateWords {
    private const val PREFS = "page_gate"
    private const val KEY_PROMPTS = "prompts"
    private const val KEY_CANCEL_PROMPTS = "cancel_prompts"
    private const val KEY_PRIVACY = "privacy"
    private const val KEY_DETAIL_TITLES = "detail_titles"
    private const val KEY_HISTORY = "history_activity"
    private const val KEY_SOURCES = "sources"
    private const val KEY_VERSION = "version"

    /** 一个来源 App 的页面规则。 */
    final class Source(
        val packageName: String,
        val label: String,
        val activities: List<String>,
        val activityHints: List<String>,
        val blockedActivityHints: List<String>,
        val allowAnyActivity: Boolean = false,
        /** 适配文件点名的 Activity：命中即放行，不受历史页正则限制。 */
        val explicitActivities: List<String> = emptyList(),
        /** 无障碍读不到文字、需要截图 OCR 的 Activity 片段（微信转账/红包）。 */
        val ocrActivities: List<String> = emptyList(),
        /** 适配文件声明的 OCR Activity：识别结果还要过成功词粗筛才入队。 */
        val gatedOcrActivities: List<String> = emptyList(),
    ) {
        val effectiveHints: List<String>
            get() = activityHints.ifEmpty { listOf(packageName) }

        fun explicitMatch(activity: String): Boolean =
            explicitActivities.any { activity.contains(it) }

        fun ocrMatch(activity: String): Boolean =
            ocrActivities.any { activity.contains(it) }

        fun gatedOcrMatch(activity: String): Boolean =
            gatedOcrActivities.any { activity.contains(it) }
    }

    /** 一次注入的全部页面规则。 */
    final class Rules(
        val prompts: List<String>,
        val cancelPrompts: List<String>,
        val privacy: List<String>,
        val detailTitles: List<String>,
        val historyActivity: Regex?,
        val sources: List<Source>,
    ) {
        fun sourceOf(packageName: String): Source? =
            sources.firstOrNull { it.packageName == packageName }
    }

    @Volatile
    private var loaded: Rules? = null

    @Volatile
    var version: Int = 0
        private set

    /** null 表示还没有注入过规则。 */
    val current: Rules? get() = loaded

    fun acceptsPackage(packageName: String): Boolean =
        loaded?.sourceOf(packageName) != null

    fun update(
        context: Context,
        version: Int,
        prompts: List<String>,
        cancelPrompts: List<String>,
        privacy: List<String>,
        detailTitles: List<String>,
        historyActivity: String?,
        sources: List<Source>,
    ) {
        val rules = Rules(
            prompts = prompts.filter { it.isNotBlank() },
            cancelPrompts = cancelPrompts.filter { it.isNotBlank() },
            privacy = privacy.filter { it.isNotBlank() },
            detailTitles = detailTitles.filter { it.isNotBlank() },
            historyActivity = historyActivity
                ?.takeIf { it.isNotBlank() }
                ?.let { Regex(it, RegexOption.IGNORE_CASE) },
            sources = sources.filter { it.packageName.isNotBlank() },
        )
        loaded = rules
        this.version = version
        // 无障碍服务可能比 Flutter 引擎活得久，落盘后服务重连也能读到。
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY_PROMPTS, rules.prompts.joinToString("\n"))
            .putString(KEY_CANCEL_PROMPTS, rules.cancelPrompts.joinToString("\n"))
            .putString(KEY_PRIVACY, rules.privacy.joinToString("\n"))
            .putString(KEY_DETAIL_TITLES, rules.detailTitles.joinToString("\n"))
            .putString(KEY_HISTORY, historyActivity)
            .putString(KEY_SOURCES, encodeSources(rules.sources))
            .putInt(KEY_VERSION, version)
            .apply()
    }

    /** 服务连接时调用；已有内存规则时不重复读盘。 */
    fun load(context: Context) {
        if (loaded != null) return
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val prompts = prefs.getString(KEY_PROMPTS, null) ?: return
        loaded = Rules(
            prompts = prompts.lines().filter { it.isNotBlank() },
            cancelPrompts = prefs.getString(KEY_CANCEL_PROMPTS, null)
                ?.lines()
                ?.filter { it.isNotBlank() }
                ?: emptyList(),
            privacy = prefs.getString(KEY_PRIVACY, null)
                ?.lines()
                ?.filter { it.isNotBlank() }
                ?: emptyList(),
            detailTitles = prefs.getString(KEY_DETAIL_TITLES, null)
                ?.lines()
                ?.filter { it.isNotBlank() }
                ?: emptyList(),
            historyActivity = prefs.getString(KEY_HISTORY, null)
                ?.takeIf { it.isNotBlank() }
                ?.let { Regex(it, RegexOption.IGNORE_CASE) },
            sources = decodeSources(prefs.getString(KEY_SOURCES, null)),
        )
        version = prefs.getInt(KEY_VERSION, 0)
    }

    private fun encodeSources(sources: List<Source>): String =
        JSONArray().apply {
            for (source in sources) {
                put(
                    JSONObject().apply {
                        put("package", source.packageName)
                        put("label", source.label)
                        put("activities", JSONArray(source.activities))
                        put("hints", JSONArray(source.activityHints))
                        put("blocked", JSONArray(source.blockedActivityHints))
                        put("allowAny", source.allowAnyActivity)
                        put("explicit", JSONArray(source.explicitActivities))
                        put("ocr", JSONArray(source.ocrActivities))
                        put("ocrGated", JSONArray(source.gatedOcrActivities))
                    },
                )
            }
        }.toString()

    private fun decodeSources(text: String?): List<Source> {
        if (text.isNullOrBlank()) return emptyList()
        val array = try {
            JSONArray(text)
        } catch (_: Exception) {
            return emptyList()
        }
        return buildList {
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val packageName = item.optString("package")
                if (packageName.isBlank()) continue
                add(
                    Source(
                        packageName = packageName,
                        label = item.optString("label"),
                        activities = item.optJSONArray("activities").strings(),
                        activityHints = item.optJSONArray("hints").strings(),
                        blockedActivityHints = item.optJSONArray("blocked").strings(),
                        allowAnyActivity = item.optBoolean("allowAny", false),
                        explicitActivities = item.optJSONArray("explicit").strings(),
                        ocrActivities = item.optJSONArray("ocr").strings(),
                        gatedOcrActivities = item.optJSONArray("ocrGated").strings(),
                    ),
                )
            }
        }
    }

    private fun JSONArray?.strings(): List<String> {
        if (this == null) return emptyList()
        return buildList {
            for (index in 0 until length()) {
                val value = optString(index)
                if (value.isNotBlank()) add(value)
            }
        }
    }
}
