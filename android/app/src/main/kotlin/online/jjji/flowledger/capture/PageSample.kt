package online.jjji.flowledger.capture

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 未识别页面的本机样本。只在页面形态像单笔支付/账单、且没有隐私词时落盘，
 * 记录包名、Activity、时间与页面文字；不联网、不主动上传，用户导出诊断时
 * 一起带走，用来补页面适配文件。
 */
object PageSample {
    private const val TAG = "FlowLedger"
    private const val FILE_NAME = "page_samples.jsonl"
    private const val MAX_SAMPLES = 20
    private const val MAX_LINES = 200
    private const val MAX_BYTES = 128 * 1024
    private const val MAX_SEEN = 200
    private val lock = Any()
    private val seen = LinkedHashSet<String>()

    /** 只采「可能是支付页」的拒绝原因；密码页、历史列表不采。 */
    private val SAMPLE_REASONS = setOf(
        PageGate.REASON_SUCCESS_WORD,
        PageGate.REASON_ACTIVITY,
        PageGate.REASON_DETAIL_NO_VISIT,
        PageGate.REASON_DETAIL_NO_FIELDS,
    )

    private val MONEY = Regex("[¥￥]|\\d+\\s*元|\\d+\\.\\d{1,2}")
    private val PAYMENT_WORDS = listOf(
        "支付",
        "付款",
        "收款",
        "退款",
        "账单",
        "订单",
        "金额",
        "实付",
    )
    private val RESULT_WORDS = listOf(
        "成功",
        "完成",
        "已支付",
        "已付款",
        "到账",
        "已收款",
        "回首页",
        "返回商家",
    )

    fun record(context: Context, snapshot: PageSnapshot, reason: String) {
        if (reason !in SAMPLE_REASONS) return
        if (snapshot.editable || snapshot.truncated) return

        val lines = snapshot.lines
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .take(MAX_LINES)
        if (lines.isEmpty()) return

        val privacy = PageGateWords.current?.privacy ?: emptyList()
        if (lines.any { line -> privacy.any { line.contains(it) } }) return
        if (lines.none { MONEY.containsMatchIn(it) }) return
        if (lines.none { line -> PAYMENT_WORDS.any { line.contains(it) } }) return

        // 详情/历史页必须露出单号，或时间 + 付款方式；结果页没有成功词时，
        // 才允许用「成功 / 完成 / 到账」这类结果词兜底，避免把聊天页当样本。
        val singleBill = PageFields.hasDetailFields(lines) ||
            (
                reason == PageGate.REASON_SUCCESS_WORD &&
                    lines.any { line -> RESULT_WORDS.any { line.contains(it) } }
                )
        if (!singleBill) return

        val key = "${snapshot.packageName}|${snapshot.activity}|${lines.joinToString("\n")}"
        val label = PageGateWords.current
            ?.sourceOf(snapshot.packageName)
            ?.label
            .orEmpty()
        val record = JSONObject().apply {
            put("at", timestamp())
            put("package", snapshot.packageName)
            put("app", label)
            put("activity", snapshot.activity)
            put("reason", reason)
            put("lines", JSONArray(lines))
        }
        write(context, key, record)
    }

    private fun write(context: Context, key: String, record: JSONObject) {
        synchronized(lock) {
            if (!seen.add(key)) return
            if (seen.size > MAX_SEEN) {
                val iterator = seen.iterator()
                iterator.next()
                iterator.remove()
            }
            try {
                val directory = File(context.filesDir, "diagnostics").apply { mkdirs() }
                val file = File(directory, FILE_NAME)
                val existing = if (file.exists()) {
                    file.readLines().filter { it.isNotBlank() }
                } else {
                    emptyList()
                }
                val kept = (existing + record.toString()).takeLast(MAX_SAMPLES)
                file.writeText(kept.joinToString("\n", postfix = "\n"))
                if (file.length() > MAX_BYTES) {
                    val tail = file.readLines().filter { it.isNotBlank() }
                        .takeLast(MAX_SAMPLES / 2)
                    file.writeText(tail.joinToString("\n", postfix = "\n"))
                }
            } catch (error: Exception) {
                Log.e(TAG, "page sample write failed", error)
            }
        }
    }

    private fun timestamp(): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSSXXX", Locale.US).format(Date())
}
