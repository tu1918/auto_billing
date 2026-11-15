package com.tuxjie.flowledger.capture

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.view.accessibility.AccessibilityEvent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import android.widget.Toast
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 解压码悬浮球：只在支付类 App 前台出现，用户点一下才截图识别当前页。
 *
 * 微信支付的账单消息混在公众号聊天里，条数与位置都不固定，自动截图无法
 * 判断用户有没有翻到那一屏（旁边还有支付成功、自动续费等干扰卡片），
 * 所以触发权交给用户：点一下 = 「这一屏就是要记的解压码消息」。
 *
 * 识别结果作为整页文字进 page 队列，带 `passwordPage=true`，由 Dart 侧统一
 * 取码；这类事件只用来取码，不进流水。
 */
object PasswordBall {
    /** 与 PageOcr 保持一致：低于这个版本没有可用的截图 OCR。 */
    private const val OCR_MIN_SDK = 34
    private val packages = setOf(WECHAT_PACKAGE, ALIPAY_PACKAGE)

    private var service: AccessibilityService? = null
    private var manager: WindowManager? = null
    private var ball: TextView? = null
    private var shown = false

    /**
     * 只在切换窗口时判断显隐：内容变化事件来自系统 UI、输入法等各处，
     * 跟着它们走会让悬浮球被反复拆装。
     */
    fun onWindowEvent(service: AccessibilityService, event: AccessibilityEvent) {
        if (event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        this.service = service
        // 加自己的悬浮窗也会触发一次「窗口切换」，事件包名是本应用；
        // 所以按「当前活动窗口属于谁」判断，而不是按事件来自谁。
        val packageName = activePackage(service) ?: event.packageName?.toString()
        if (packageName in packages) show(service) else hide()
    }

    private fun activePackage(service: AccessibilityService): String? {
        val window = try {
            service.windows.firstOrNull { it.isActive }
        } catch (_: Exception) {
            null
        } ?: return null
        val root = try {
            window.root
        } catch (_: Exception) {
            null
        } ?: return null
        return try {
            root.packageName?.toString()
        } finally {
            root.recycle()
        }
    }

    fun detach() {
        hide()
        service = null
    }

    fun show(service: AccessibilityService) {
        this.service = service
        if (shown || Build.VERSION.SDK_INT < OCR_MIN_SDK) return

        val density = service.resources.displayMetrics.density
        val size = (52 * density).roundToInt()
        val view = TextView(service).apply {
            text = "码"
            setTextColor(Color.WHITE)
            textSize = 17f
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0xCC212121.toInt())
            }
            alpha = 0.92f
        }
        val params = WindowManager.LayoutParams(
            size,
            size,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = (8 * density).roundToInt()
            y = (180 * density).roundToInt()
        }

        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var dragging = false
        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = params.x
                    startY = params.y
                    dragging = false
                    true
                }

                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (abs(dx) > 8 || abs(dy) > 8) dragging = true
                    if (dragging) {
                        // gravity 带 END：x 变大是往左，所以横向取反。
                        params.x = startX - dx.roundToInt()
                        params.y = startY + dy.roundToInt()
                        try {
                            manager?.updateViewLayout(view, params)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }

                MotionEvent.ACTION_UP -> {
                    if (!dragging) recognize()
                    true
                }

                else -> false
            }
        }

        val windowManager =
            service.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return
        try {
            windowManager.addView(view, params)
        } catch (error: Exception) {
            CaptureLog.log(
                service,
                "warning",
                "capture.password_ball_failed",
                mapOf("error" to error.message),
            )
            return
        }
        manager = windowManager
        ball = view
        shown = true
    }

    fun hide() {
        val view = ball ?: return
        ball = null
        shown = false
        try {
            manager?.removeView(view)
        } catch (_: Exception) {
        }
        manager = null
    }

    private fun recognize() {
        val service = service ?: return
        val window = service.windows.firstOrNull { it.isActive }
            ?: service.windows.firstOrNull { it.isFocused }
        if (window == null) {
            toast("没找到当前页面")
            return
        }
        val root = try {
            window.root
        } catch (_: Exception) {
            null
        }
        val packageName = try {
            root?.packageName?.toString().orEmpty()
        } finally {
            root?.recycle()
        }
        if (packageName !in packages) {
            toast("当前页面不是支付应用")
            return
        }

        toast("正在识别…")
        CaptureLog.log(service, "info", "capture.password_ball_tap", mapOf("package" to packageName))
        PageOcr.recognize(service, window.id, "password-ball", retry = false) callback@{
                lines,
                error,
            ->
            if (error != null) {
                toast("识别失败：$error")
                return@callback
            }
            val privacy = PageGateWords.current?.privacy ?: emptyList()
            val usable = lines.asSequence()
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .filter { keepLine(it, privacy) }
                .distinct()
                .take(200)
                .toList()
            if (usable.isEmpty()) {
                toast("没认出文字")
                return@callback
            }
            PageWatcher.enqueuePasswordPage(service, packageName, usable)
            CaptureLog.log(
                service,
                "info",
                "capture.password_ball_done",
                mapOf("package" to packageName, "lines" to usable.size),
            )
            toast("已记录这一页，回到账本会用它试解")
        }
    }

    /** 「密码」是隐私词，但解压码行本身就需要它，只对这种形态放行。 */
    private fun keepLine(line: String, privacy: List<String>): Boolean {
        if (privacy.none { line.contains(it) }) return true
        val looksLikeCode = line.contains("解压") ||
            line.contains("提取码") ||
            line.contains("口令")
        return looksLikeCode && codeToken.containsMatchIn(line)
    }

    private val codeToken = Regex("(?<![0-9A-Za-z])[A-Za-z0-9]{4,8}(?![0-9A-Za-z])")

    private fun toast(message: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(service, message, Toast.LENGTH_SHORT).show()
        }
    }
}
