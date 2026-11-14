package com.tuxjie.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.os.Build

/**
 * 空树页的可行性探针。无障碍树只剩一个根节点时，页面上的字只存在于像素里；
 * 这里只回答「这个窗口能不能被无障碍截到」，不落盘、不 OCR。
 */
object ScreenProbe {
    private const val MIN_SDK = 34
    private const val INTERVAL_MS = 5_000L

    private var lastProbeAt = 0L

    fun probe(service: AccessibilityService, windowId: Int, activity: String) {
        if (Build.VERSION.SDK_INT < MIN_SDK) return
        synchronized(this) {
            val now = System.currentTimeMillis()
            if (now - lastProbeAt < INTERVAL_MS) return
            lastProbeAt = now
        }
        try {
            service.takeScreenshotOfWindow(
                windowId,
                service.mainExecutor,
                object : AccessibilityService.TakeScreenshotCallback {
                    override fun onSuccess(result: AccessibilityService.ScreenshotResult) {
                        val buffer = result.hardwareBuffer
                        CaptureLog.log(
                            service,
                            "info",
                            "capture.screen_probe",
                            mapOf(
                                "activity" to activity,
                                "ok" to true,
                                "width" to buffer.width,
                                "height" to buffer.height,
                            ),
                        )
                        buffer.close()
                    }

                    override fun onFailure(errorCode: Int) {
                        CaptureLog.log(
                            service,
                            "info",
                            "capture.screen_probe",
                            mapOf(
                                "activity" to activity,
                                "ok" to false,
                                "error" to errorCode,
                                "errorName" to nameOf(errorCode),
                            ),
                        )
                    }
                },
            )
        } catch (error: Exception) {
            CaptureLog.log(
                service,
                "error",
                "capture.screen_probe_failed",
                mapOf("activity" to activity, "error" to error.message),
            )
        }
    }

    private fun nameOf(errorCode: Int): String = when (errorCode) {
        1 -> "internal_error"
        2 -> "no_accessibility_access"
        3 -> "interval_time_short"
        4 -> "invalid_display"
        5 -> "invalid_window"
        6 -> "secure_window"
        else -> "unknown"
    }
}
