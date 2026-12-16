package online.jjji.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.hardware.HardwareBuffer
import android.os.Build
import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import java.util.concurrent.Executors

/**
 * 空树页的像素通道：截图、跑本机中文 OCR、把结果按阅读顺序还原成行。
 *
 * 只在无障碍读不到文字的页面上用（微信转账/红包这类自绘页面）。截图不落盘，
 * 识别完就回收；输出仍是纯文本行，喂给和页面文本完全相同的队列与解析链路。
 */
object PageOcr {
    private const val TAG = "FlowLedgerOcr"
    private const val MIN_SDK = 34
    private const val SHOT_INTERVAL_MS = 3_000L

    /** ML Kit 的 Task 回调默认回主线程；这里统一放到单线程，避免占 UI 线程。 */
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "flowledger-ocr").apply {
            isDaemon = true
            // 这个线程挂掉会带走整个进程，连带把已绑定的无障碍服务一起杀穿。
            setUncaughtExceptionHandler { thread, error ->
                Log.e(TAG, "uncaught in ${thread.name}", error)
            }
        }
    }

    private val recognizer by lazy {
        TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
    }

    private val lastShotAt = HashMap<String, Long>()
    private val inFlight = HashSet<String>()

    /**
     * 截图并识别 [windowId] 对应的窗口。同一窗口 3 秒内只截一次，
     * 上一次还没返回时直接跳过。[onDone] 可能在任何线程回调。
     */
    fun recognize(
        service: AccessibilityService,
        windowId: Int,
        activity: String,
        retry: Boolean = false,
        onDone: (lines: List<String>, error: String?) -> Unit,
    ) {
        if (Build.VERSION.SDK_INT < MIN_SDK) {
            onDone(emptyList(), "sdk_too_low")
            return
        }

        val key = "$windowId|$activity"
        synchronized(this) {
            if (!inFlight.add(key)) return
            val now = System.currentTimeMillis()
            val previous = lastShotAt[key]
            // 转场帧空读后的补读要跳过 3 秒节流，否则会被直接吞掉。
            if (!retry && previous != null && now - previous < SHOT_INTERVAL_MS) {
                inFlight.remove(key)
                return
            }
            lastShotAt[key] = now
        }

        try {
            service.takeScreenshotOfWindow(
                windowId,
                executor,
                object : AccessibilityService.TakeScreenshotCallback {
                    override fun onSuccess(result: AccessibilityService.ScreenshotResult) {
                        try {
                            handleShot(key, result, onDone)
                        } catch (error: Throwable) {
                            done(key, onDone, emptyList(), "ocr_failed:" + error.javaClass.simpleName + ":" + error.message)
                        }
                    }

                    override fun onFailure(errorCode: Int) {
                        done(key, onDone, emptyList(), "screenshot_$errorCode")
                    }
                },
            )
        } catch (error: Exception) {
            done(key, onDone, emptyList(), "screenshot_failed")
        }
    }

    /**
     * 用户主动分享进来的图片：不是无障碍截图，所以不受 SDK 34 与 3 秒节流限制，
     * 也不读任何窗口。[bitmap] 交给本函数回收；[onDone] 可能在任何线程回调。
     */
    fun recognizeShared(
        bitmap: Bitmap,
        key: String,
        onDone: (lines: List<String>, error: String?) -> Unit,
    ) {
        if (!synchronized(this) { inFlight.add(key) }) {
            bitmap.recycle()
            onDone(emptyList(), "in_flight")
            return
        }
        try {
            recognizeBitmap(key, bitmap, onDone)
        } catch (error: Throwable) {
            bitmap.recycle()
            done(
                key,
                onDone,
                emptyList(),
                "recognize_failed:" + error.javaClass.simpleName + ":" + error.message,
            )
        }
    }

    private fun handleShot(
        key: String,
        result: AccessibilityService.ScreenshotResult,
        onDone: (List<String>, String?) -> Unit,
    ) {
        val buffer = result.hardwareBuffer
        val geometry = buffer.width.toString() + "x" + buffer.height + "/" + buffer.format
        var failure: String? = null
        val bitmap = try {
            softwareBitmapOf(buffer, result.colorSpace)
        } catch (error: Exception) {
            failure = error.javaClass.simpleName + ":" + error.message
            null
        } finally {
            buffer.close()
        }
        if (bitmap == null) {
            done(key, onDone, emptyList(), "bitmap_failed:$geometry:" + (failure ?: "wrap_null"))
            return
        }
        try {
            recognizeBitmap(key, bitmap, onDone)
        } catch (error: Throwable) {
            bitmap.recycle()
            done(key, onDone, emptyList(), "recognize_failed:" + error.javaClass.simpleName + ":" + error.message)
        }
    }

    private fun recognizeBitmap(
        key: String,
        bitmap: Bitmap,
        onDone: (List<String>, String?) -> Unit,
    ) {
        val image = InputImage.fromBitmap(bitmap, 0)
        recognizer.process(image)
            .addOnSuccessListener(executor) { text ->
                bitmap.recycle()
                done(key, onDone, linesOf(text), null)
            }
            .addOnFailureListener(executor) { error ->
                bitmap.recycle()
                done(key, onDone, emptyList(), "recognize_failed:${error.message}")
            }
    }

    private fun done(
        key: String,
        onDone: (List<String>, String?) -> Unit,
        lines: List<String>,
        error: String?,
    ) {
        val active = synchronized(this) { inFlight.remove(key) }
        if (!active) return
        onDone(lines, error)
    }

    /**
     * 硬件位图不能直接交给 ML Kit：先转成 ARGB_8888 普通位图，原 buffer 由调用方关闭。
     *
     * 截图 buffer 带 GPU_SAMPLED_IMAGE 用途，wrap 出来的是硬件位图。硬件位图画不进
     * 软件 Canvas（"Software rendering doesn't support hardware bitmaps"），所以优先用
     * copy() 让图形引擎做转换，失败再退回画布路径。
     */
    private fun softwareBitmapOf(
        buffer: HardwareBuffer,
        colorSpace: ColorSpace?,
    ): Bitmap? {
        val hardware = Bitmap.wrapHardwareBuffer(buffer, colorSpace) ?: return null
        hardware.copy(Bitmap.Config.ARGB_8888, false)?.let { return it }
        return try {
            val software = Bitmap.createBitmap(
                hardware.width,
                hardware.height,
                Bitmap.Config.ARGB_8888,
            )
            Canvas(software).apply {
                drawColor(Color.WHITE)
                drawBitmap(hardware, 0f, 0f, null)
            }
            software
        } catch (_: Exception) {
            null
        }
    }

    /**
     * ML Kit 不保证行序。按行框从上到下、同行从左到右重排，
     * 这样「标签在上、值在下」「金额在行尾」仍能被现有解析器读到。
     */
    private fun linesOf(text: Text): List<String> {
        val entries = mutableListOf<Pair<String, FloatArray>>()
        for (block in text.textBlocks) {
            for (line in block.lines) {
                val content = line.text.trim()
                if (content.isEmpty()) continue
                val box = line.boundingBox
                entries.add(content to floatArrayOf(box?.centerY()?.toFloat() ?: 0f, box?.left?.toFloat() ?: 0f))
            }
        }
        return entries
            .sortedWith(compareBy({ it.second[0] }, { it.second[1] }))
            .map { it.first }
    }
}
