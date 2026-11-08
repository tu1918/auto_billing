package com.tuxjie.flowledger.capture

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.util.UUID

/**
 * 通知与短信的本地队列。采集回调只做追加，不跑解析；
 * Dart 侧 drain 后解析入库，成功再 ack。
 *
 * pending.jsonl 是新事件；drain 时原子改名为 draining.jsonl，
 * 这样即使 App 在处理中途被杀，下一次还能拿到同一批事件。
 */
object CaptureStore {
    private const val DIRECTORY = "capture"
    private const val PENDING = "pending.jsonl"
    private const val DRAINING = "draining.jsonl"
    private val lock = Any()

    fun enqueue(
        context: Context,
        source: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?> = emptyMap(),
    ) {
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
        synchronized(lock) {
            try {
                File(directory(context), PENDING).appendText(event.toString() + "\n")
                CaptureLog.log(
                    context,
                    "info",
                    "capture.queued",
                    mapOf(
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
                    mapOf("source" to source, "error" to error.message),
                )
            }
        }
    }

    fun drain(context: Context): List<Map<String, Any?>> {
        synchronized(lock) {
            val directory = directory(context)
            val pending = File(directory, PENDING)
            val draining = File(directory, DRAINING)
            if (!draining.exists() && pending.exists()) {
                if (!pending.renameTo(draining)) {
                    try {
                        draining.writeText(pending.readText())
                        pending.delete()
                        CaptureLog.log(context, "warning", "capture.handoff_copied")
                    } catch (error: Exception) {
                        CaptureLog.log(
                            context,
                            "error",
                            "capture.handoff_failed",
                            mapOf("error" to error.message),
                        )
                    }
                }
            }

            val events = mutableListOf<Map<String, Any?>>()
            if (draining.exists()) {
                draining.forEachLine { line ->
                    if (line.isNotBlank()) {
                        try {
                            val event = JSONObject(line)
                            events.add(
                                mapOf(
                                    "id" to event.optString("id"),
                                    "source" to event.optString("source"),
                                    "payload" to event.optString("payload"),
                                    "occurredAtMs" to event.optLong(
                                        "occurredAtMs",
                                        System.currentTimeMillis(),
                                    ),
                                    "meta" to jsonToMap(event.optJSONObject("meta")),
                                ),
                            )
                        } catch (error: Exception) {
                            CaptureLog.log(
                                context,
                                "warning",
                                "capture.bad_event",
                                mapOf("error" to error.message),
                            )
                        }
                    }
                }
            }
            if (events.isNotEmpty()) {
                CaptureLog.log(
                    context,
                    "info",
                    "capture.drained",
                    mapOf(
                        "count" to events.size,
                        "pending" to pendingCount(context),
                    ),
                )
            }
            return events
        }
    }

    fun ack(context: Context) {
        synchronized(lock) {
            val file = File(directory(context), DRAINING)
            if (file.exists() && !file.delete()) {
                CaptureLog.log(context, "warning", "capture.ack_failed")
            } else {
                CaptureLog.log(context, "info", "capture.acked")
            }
        }
    }

    fun pendingCount(context: Context): Int {
        synchronized(lock) {
            val directory = directory(context)
            return countLines(File(directory, PENDING)) +
                countLines(File(directory, DRAINING))
        }
    }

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

    private fun countLines(file: File): Int {
        if (!file.exists()) return 0
        return try {
            file.readLines().count { it.isNotBlank() }
        } catch (_: Exception) {
            0
        }
    }

    private fun directory(context: Context): File =
        File(context.filesDir, DIRECTORY).apply { mkdirs() }
}
