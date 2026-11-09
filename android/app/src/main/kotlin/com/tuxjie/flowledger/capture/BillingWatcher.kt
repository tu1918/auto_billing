package com.tuxjie.flowledger.capture

import android.content.Context

/**
 * 一个采集来源（通知 / 短信 / 支付页面）。各来源彼此并列，没有优先级：
 * 这里只做传输层过滤，语义解析留给 Dart。队列按来源分目录，见 [CaptureStore]。
 */
interface BillingWatcher {
    val id: String

    fun status(context: Context): Map<String, Any?>

    fun requestPermission(context: Context)

    fun start(context: Context) {}

    fun stop(context: Context) {}

    /**
     * 判断一条原始事件是否值得入队；命中就写进 [id] 对应的队列，
     * 不命中只在日志里留元数据，不保存正文。
     */
    fun enqueue(
        context: Context,
        kind: String,
        payload: String,
        occurredAtMs: Long,
        meta: Map<String, String?>,
    )
}
