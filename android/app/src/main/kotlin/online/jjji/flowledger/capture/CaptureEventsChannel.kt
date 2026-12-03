package online.jjji.flowledger.capture

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/**
 * 把「事件已完整落盘」的进程内通知转成 Flutter 事件。
 * 没有 Dart 订阅方时不注册 listener，事件只留在 pending/，等下一次 poll。
 */
class CaptureEventsChannel(private val context: Context) :
    EventChannel.StreamHandler,
    CaptureQueueListener {

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        CaptureStore.setListener(this)
        CaptureLog.log(context, "info", "capture.signal_listener_attached")
    }

    override fun onCancel(arguments: Any?) {
        detach()
    }

    override fun onPending(queue: String) {
        main.post {
            val events = sink ?: return@post
            try {
                events.success(mapOf("queue" to queue))
            } catch (error: Exception) {
                CaptureLog.log(
                    context,
                    "warning",
                    "capture.signal_failed",
                    mapOf("queue" to queue, "error" to error.message),
                )
            }
        }
    }

    /** Activity 销毁时兜底注销，避免 listener 指向已 detach 的 sink。 */
    fun detach() {
        val attached = sink != null
        sink = null
        CaptureStore.setListener(null)
        if (attached) {
            CaptureLog.log(context, "info", "capture.signal_listener_detached")
        }
    }
}
