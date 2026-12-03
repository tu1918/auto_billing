package online.jjji.flowledger.capture

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** 待处理事件完整落盘后的进程内通知。没有订阅方时为 null。 */
fun interface CaptureQueueListener {
    fun onPending(queue: String)
}

/**
 * 按来源分目录的本地队列（capture/<queue>/）。
 *
 * 一条事件一个文件：先写同目录临时文件再 rename，完整落盘后才通知
 * [CaptureQueueListener]；Dart 侧 drain 成功后把本轮文件从 pending/ 移到
 * processed/，每个来源只保留最近 [MAX_PROCESSED] 条供本机排障。
 */
object CaptureStore {
    private const val DIRECTORY = "capture"
    private const val PENDING = "pending"
    private const val PROCESSED = "processed"
    private const val LEGACY_PENDING = "pending.jsonl"
    private const val LEGACY_DRAINING = "draining.jsonl"
    private const val MAX_PROCESSED = 200
    private const val JSON_SUFFIX = ".json"

    private val lock = Any()

    /** 本轮 drain 返回的文件；ack 只归档这些，drain 之后新写入的保持待处理。 */
    private val drained = mutableMapOf<String, List<File>>()

    @Volatile
    private var listener: CaptureQueueListener? = null

    fun setListener(value: CaptureQueueListener?) {
        listener = value
    }

    fun enqueue(
        context: Context,
        queue: String,
        source: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?> = emptyMap(),
    ) {
        if (!PrivacyGate.granted(context)) {
            CaptureLog.log(
                context,
                "debug",
                "capture.blocked_no_consent",
                mapOf("queue" to queue, "source" to source),
            )
            return
        }
        val event = JSONObject().apply {
            put("id", UUID.randomUUID().toString())
            put("source", source)
            put("payload", payload)
            put("occurredAtMs", occurredAtMs)
            put(
                "meta",
                JSONObject().apply {
                    for ((key, value) in meta) {
                        if (value != null) put(key, value)
                    }
                },
            )
        }
        var written = false
        synchronized(lock) {
            try {
                migrateLegacy(context, queue)
                writeAtomically(
                    directory = pendingDirectory(context, queue),
                    name = fileNameOf(event),
                    text = event.toString(),
                )
                written = true
                CaptureLog.log(
                    context,
                    "info",
                    "capture.queued",
                    mapOf(
                        "queue" to queue,
                        "source" to source,
                        "id" to event.getString("id"),
                        "payloadBytes" to payload.toByteArray(Charsets.UTF_8).size,
                    ),
                )
            } catch (error: Exception) {
                CaptureLog.log(
                    context,
                    "error",
                    "capture.enqueue_failed",
                    mapOf(
                        "queue" to queue,
                        "source" to source,
                        "error" to error.message,
                    ),
                )
            }
        }
        // 落盘成功后再发信号；监听器自己在主线程转发，不占用队列锁。
        if (written) listener?.onPending(queue)
    }

    fun drain(context: Context, queue: String): List<Map<String, Any?>> {
        synchronized(lock) {
            migrateLegacy(context, queue)
            val files = pendingFiles(context, queue)
            val events = mutableListOf<Map<String, Any?>>()
            for (file in files) {
                readEvent(context, queue, file)?.let(events::add)
            }
            drained[queue] = files
            if (events.isNotEmpty()) {
                CaptureLog.log(
                    context,
                    "info",
                    "capture.drained",
                    mapOf(
                        "queue" to queue,
                        "count" to events.size,
                        "files" to files.size,
                        "pending" to pendingFiles(context, queue).size,
                    ),
                )
            }
            return events
        }
    }

    fun ack(context: Context, queue: String) {
        synchronized(lock) {
            val batch = drained.remove(queue).orEmpty()
            val processed = processedDirectory(context, queue)
            var archived = 0
            for (file in batch) {
                if (!file.exists()) continue
                if (moveFile(file, File(processed, file.name))) {
                    archived++
                } else {
                    CaptureLog.log(
                        context,
                        "warning",
                        "capture.ack_failed",
                        mapOf("queue" to queue, "file" to file.name),
                    )
                }
            }
            prune(processed)
            CaptureLog.log(
                context,
                "info",
                "capture.acked",
                mapOf("queue" to queue, "archived" to archived),
            )
        }
    }

    fun pendingCount(context: Context, queue: String): Int {
        synchronized(lock) {
            migrateLegacy(context, queue)
            return pendingFiles(context, queue).size
        }
    }

    /** 旧版 pending.jsonl / draining.jsonl 逐行迁到 pending/；失败时保留旧文件下次重试。 */
    private fun migrateLegacy(context: Context, queue: String) {
        val directory = queueDirectory(context, queue)
        var migrated = 0
        for (name in listOf(LEGACY_PENDING, LEGACY_DRAINING)) {
            val legacy = File(directory, name)
            if (!legacy.exists()) continue

            val lines = try {
                legacy.readLines()
            } catch (error: Exception) {
                CaptureLog.log(
                    context,
                    "warning",
                    "capture.legacy_read_failed",
                    mapOf("queue" to queue, "file" to name, "error" to error.message),
                )
                continue
            }

            var writeFailed = false
            for (line in lines) {
                if (line.isBlank()) continue
                val event = try {
                    JSONObject(line)
                } catch (error: Exception) {
                    // 坏行与 drain 的处理一致：只留诊断，不阻塞队列迁移。
                    CaptureLog.log(
                        context,
                        "warning",
                        "capture.bad_event",
                        mapOf("queue" to queue, "file" to name, "error" to error.message),
                    )
                    continue
                }
                try {
                    writeAtomically(
                        directory = pendingDirectory(context, queue),
                        name = fileNameOf(event),
                        text = line,
                    )
                    migrated++
                } catch (error: Exception) {
                    writeFailed = true
                    CaptureLog.log(
                        context,
                        "error",
                        "capture.legacy_write_failed",
                        mapOf("queue" to queue, "file" to name, "error" to error.message),
                    )
                }
            }
            if (!writeFailed && !legacy.delete()) {
                CaptureLog.log(
                    context,
                    "warning",
                    "capture.legacy_delete_failed",
                    mapOf("queue" to queue, "file" to name),
                )
            }
        }
        if (migrated > 0) {
            CaptureLog.log(
                context,
                "info",
                "capture.legacy_migrated",
                mapOf("queue" to queue, "count" to migrated),
            )
        }
    }

    /**
     * 文件名前缀是补零的毫秒时间戳，既保证 drain 按时间顺序，
     * 也让迁移可以重复执行：同一事件写出的文件名不变。
     */
    private fun fileNameOf(event: JSONObject): String {
        val occurredAtMs = event.optLong("occurredAtMs", 0L)
        val id = event.optString("id").ifBlank { UUID.randomUUID().toString() }
        return "${occurredAtMs.toString().padStart(13, '0')}-$id$JSON_SUFFIX"
    }

    private fun writeAtomically(directory: File, name: String, text: String) {
        directory.mkdirs()
        val temp = File(directory, ".$name.tmp")
        try {
            temp.writeText(text)
            if (!temp.renameTo(File(directory, name))) {
                throw IllegalStateException("无法重命名事件文件：$name")
            }
        } catch (error: Exception) {
            temp.delete()
            throw error
        }
    }

    private fun readEvent(
        context: Context,
        queue: String,
        file: File,
    ): Map<String, Any?>? {
        return try {
            val event = JSONObject(file.readText())
            mapOf(
                "id" to event.optString("id"),
                "source" to event.optString("source"),
                "payload" to event.optString("payload"),
                "occurredAtMs" to event.optLong(
                    "occurredAtMs",
                    System.currentTimeMillis(),
                ),
                "meta" to jsonToMap(event.optJSONObject("meta")),
            )
        } catch (error: Exception) {
            CaptureLog.log(
                context,
                "warning",
                "capture.bad_event",
                mapOf("queue" to queue, "file" to file.name, "error" to error.message),
            )
            null
        }
    }

    private fun moveFile(source: File, target: File): Boolean {
        if (source.renameTo(target)) return true
        return try {
            source.copyTo(target, overwrite = true)
            source.delete()
        } catch (_: Exception) {
            false
        }
    }

    private fun prune(directory: File) {
        val files = jsonFiles(directory)
        if (files.size <= MAX_PROCESSED) return
        files.dropLast(MAX_PROCESSED).forEach { it.delete() }
    }

    private fun pendingFiles(context: Context, queue: String): List<File> =
        jsonFiles(pendingDirectory(context, queue))

    private fun jsonFiles(directory: File): List<File> =
        directory.listFiles { file -> file.isFile && file.name.endsWith(JSON_SUFFIX) }
            ?.sortedBy { it.name }
            ?: emptyList()

    private fun jsonToMap(json: JSONObject?): Map<String, String> {
        if (json == null) return emptyMap()
        val values = mutableMapOf<String, String>()
        val keys = json.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            values[key] = json.optString(key)
        }
        return values
    }

    private fun queueDirectory(context: Context, queue: String): File =
        File(File(context.filesDir, DIRECTORY), queue).apply { mkdirs() }

    private fun pendingDirectory(context: Context, queue: String): File =
        File(queueDirectory(context, queue), PENDING).apply { mkdirs() }

    private fun processedDirectory(context: Context, queue: String): File =
        File(queueDirectory(context, queue), PROCESSED).apply { mkdirs() }
}
