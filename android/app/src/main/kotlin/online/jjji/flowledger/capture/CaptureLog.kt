package online.jjji.flowledger.capture

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 采集侧诊断日志。与 Dart 的 diagnostics.log 放在同一个目录，
 * 导出诊断时一起带走。日志只写本机，不联网。
 */
object CaptureLog {
    private const val TAG = "FlowLedger"
    private const val MAX_BYTES = 256 * 1024
    private val lock = Any()

    fun log(
        context: Context,
        level: String,
        event: String,
        fields: Map<String, Any?> = emptyMap(),
    ) {
        Log.println(priorityOf(level), TAG, "$event $fields")
        synchronized(lock) {
            try {
                val directory = File(context.filesDir, "diagnostics").apply { mkdirs() }
                val file = File(directory, "capture.log")
                val line = JSONObject().apply {
                    put("at", timestamp())
                    put("level", level)
                    put("event", event)
                    put(
                        "fields",
                        JSONObject().apply {
                            for ((key, value) in fields) {
                                if (value != null) put(key, value)
                            }
                        },
                    )
                }
                file.appendText(line.toString() + "\n")
                if (file.length() > MAX_BYTES) trim(file)
            } catch (error: Exception) {
                Log.e(TAG, "capture log write failed", error)
            }
        }
    }

    private fun timestamp(): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSSXXX", Locale.US).format(Date())

    private fun priorityOf(level: String): Int = when (level) {
        "debug" -> Log.DEBUG
        "warning" -> Log.WARN
        "error" -> Log.ERROR
        else -> Log.INFO
    }

    private fun trim(file: File) {
        val bytes = file.readBytes()
        var start = bytes.size - MAX_BYTES
        while (start < bytes.size && bytes[start] != '\n'.code.toByte()) start++
        start++
        val temp = File(file.parentFile, "${file.name}.tmp")
        temp.writeBytes(bytes.copyOfRange(start, bytes.size))
        if (!temp.renameTo(file)) {
            file.writeBytes(temp.readBytes())
            temp.delete()
        }
    }
}
