package online.jjji.flowledger.capture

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
 * 解压码悬浮球：开启后常驻在所有界面上，用户点一下才截图识别当前页。
 *
 * 不按前台应用显隐：球在微信 / 支付宝之外收起时，用户无法判断开关到底有没有
 * 生效，所以只要开关开着就一直显示；识别仍只对支付类 App 生效。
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
    private const val PREFS = "flowledger_password_ball"
    private const val KEY_ENABLED = "enabled"
    private const val LONG_PRESS_MS = 1000L
    private const val REASON_SERVICE_NOT_RUNNING = "service_not_running"
    private const val REASON_UNSUPPORTED_SDK = "unsupported_sdk"
    private const val REASON_ADD_FAILED = "add_failed"
    private val packages = setOf(WECHAT_PACKAGE, ALIPAY_PACKAGE)

    /** Android 14 起才有 takeScreenshot，低版本既没有悬浮球也没有 OCR。 */
    fun isSupported(): Boolean = Build.VERSION.SDK_INT >= OCR_MIN_SDK

    private var service: AccessibilityService? = null
    private var manager: WindowManager? = null
    private var ball: TextView? = null
    private var shown = false

    /** 开关可能由 Flutter 写、服务自己读；同一进程里直接读这个值。 */
    @Volatile
    private var enabled = true

    /** 识别成功后的「完成」态：再点一下才收起，避免用户没看到结果球就没了。 */
    private var completed = false
    private var recognizing = false

    /** 系统不支持时每次窗口切换都会走到这里，只记第一条，免得刷满日志。 */
    private var unsupportedLogged = false

    private val main = Handler(Looper.getMainLooper())

    /** 服务连上时读回落盘的开关；Flutter 没起过也要和上次一致。 */
    fun load(context: Context) {
        enabled = isEnabled(context)
    }

    fun isEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_ENABLED, true)

    /**
     * 落盘开关并尽力让悬浮球跟着变。打开失败时返回原因，界面据此给出提示：
     * 服务没绑定、系统版本过低、悬浮窗被系统拒绝，这三种在用户侧看起来
     * 都是「开关开了但没球」。
     */
    fun setEnabled(context: Context, value: Boolean): Map<String, Any?> {
        enabled = value
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, value)
            .apply()
        if (!value) {
            hide()
            return mapOf("enabled" to false)
        }
        val service = this.service ?: run {
            CaptureLog.log(context, "warning", "capture.password_ball_no_service")
            return mapOf(
                "enabled" to true,
                "shown" to false,
                "reason" to REASON_SERVICE_NOT_RUNNING,
            )
        }
        if (!isSupported()) {
            logUnsupported(service)
            return mapOf(
                "enabled" to true,
                "shown" to false,
                "reason" to REASON_UNSUPPORTED_SDK,
            )
        }
        return if (show(service)) {
            mapOf("enabled" to true, "shown" to true)
        } else {
            mapOf(
                "enabled" to true,
                "shown" to false,
                "reason" to REASON_ADD_FAILED,
            )
        }
    }

    /**
     * 只在切换窗口时检查一次显隐：内容变化事件来自系统 UI、输入法等各处，
     * 跟着它们走会让悬浮球被反复拆装。
     */
    fun onWindowEvent(service: AccessibilityService, event: AccessibilityEvent) {
        if (event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        this.service = service
        if (!enabled) {
            hide()
            return
        }
        // 所有窗口都显示；show() 自己会去重，切应用不会拆装悬浮球。
        show(service)
    }

    fun detach() {
        hide()
        service = null
    }

    /** 返回悬浮球当前是否显示在屏幕上；本次添加成功或本来就在都算 true。 */
    fun show(service: AccessibilityService): Boolean {
        this.service = service
        if (shown) return true
        if (!enabled) return false
        if (!isSupported()) {
            logUnsupported(service)
            return false
        }

        val density = service.resources.displayMetrics.density
        val size = (52 * density).roundToInt()
        // 拖动不能把球拖出屏幕；gravity 是 TOP|END，x/y 从右上角算。
        val maxX = (service.resources.displayMetrics.widthPixels - size)
            .coerceAtLeast(0)
        val maxY = (service.resources.displayMetrics.heightPixels - size)
            .coerceAtLeast(0)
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
        completed = false
        recognizing = false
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
        var longPressed = false
        // 到点就关，不等抬手；提前抬手或开始拖动会取消。
        val longPress = Runnable {
            if (longPressed || dragging || ball !== view) return@Runnable
            longPressed = true
            setEnabled(service, false)
            CaptureLog.log(service, "info", "capture.password_ball_long_press")
            toast("已关闭悬浮球，可在导入账单里重新开启")
        }
        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = params.x
                    startY = params.y
                    dragging = false
                    longPressed = false
                    view.postDelayed(longPress, LONG_PRESS_MS)
                    true
                }

                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (abs(dx) > 8 || abs(dy) > 8) dragging = true
                    if (dragging) {
                        view.removeCallbacks(longPress)
                        // gravity 带 END：x 变大是往左，所以横向取反。
                        params.x = (startX - dx.roundToInt()).coerceIn(0, maxX)
                        params.y = (startY + dy.roundToInt()).coerceIn(0, maxY)
                        try {
                            manager?.updateViewLayout(view, params)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }

                MotionEvent.ACTION_UP -> {
                    view.removeCallbacks(longPress)
                    if (!longPressed) {
                        when {
                            dragging -> Unit
                            completed -> {
                                hide()
                                toast("已关闭悬浮球")
                            }
                            !recognizing -> recognize()
                        }
                    }
                    true
                }

                MotionEvent.ACTION_CANCEL -> {
                    view.removeCallbacks(longPress)
                    true
                }

                else -> false
            }
        }

        val windowManager =
            service.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return false
        try {
            windowManager.addView(view, params)
        } catch (error: Exception) {
            CaptureLog.log(
                service,
                "warning",
                "capture.password_ball_failed",
                mapOf("error" to error.message),
            )
            return false
        }
        manager = windowManager
        ball = view
        shown = true
        CaptureLog.log(
            service,
            "info",
            "capture.password_ball_shown",
            mapOf("sdk" to Build.VERSION.SDK_INT),
        )
        return true
    }

    private fun logUnsupported(service: AccessibilityService) {
        if (unsupportedLogged) return
        unsupportedLogged = true
        CaptureLog.log(
            service,
            "warning",
            "capture.password_ball_unsupported",
            mapOf("sdk" to Build.VERSION.SDK_INT, "required" to OCR_MIN_SDK),
        )
    }

    fun hide() {
        val view = ball ?: return
        ball = null
        shown = false
        completed = false
        recognizing = false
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
            toast("当前页面不是微信 / 支付宝，识别不了解压码")
            return
        }

        if (recognizing) return
        recognizing = true
        toast("正在识别…")
        CaptureLog.log(service, "info", "capture.password_ball_tap", mapOf("package" to packageName))
        PageOcr.recognize(service, window.id, "password-ball", retry = false) { lines, error ->
            // OCR 回调在识别线程上；悬浮球和其中的 TextView 只能由主线程改，
            // 在识别线程里 setText 会抛 CalledFromWrongThreadException 打死整进程。
            main.post { onRecognized(packageName, lines, error) }
        }
    }

    private fun onRecognized(packageName: String, lines: List<String>, error: String?) {
        val service = service
        if (service == null) {
            recognizing = false
            return
        }
        if (error != null) {
            recognizing = false
            toast("识别失败：$error")
            return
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
            recognizing = false
            toast("没认出文字")
            return
        }
        val codes = passwordCodes(usable)
        if (codes.isEmpty()) {
            recognizing = false
            toast("没识别到解压密码，请翻到账单消息那一屏再点")
            return
        }
        PageWatcher.enqueuePasswordPage(service, packageName, usable)
        CaptureLog.log(
            service,
            "info",
            "capture.password_ball_done",
            mapOf("package" to packageName, "lines" to usable.size),
        )
        recognizing = false
        completed = true
        render(completed = true)
        val preview = codes.take(3).joinToString("、")
        val suffix = if (codes.size > 3) " 等 ${codes.size} 个" else ""
        toast("已识别解压码：$preview$suffix，点击「完成」关闭悬浮球")
    }

    /** 「密码」是隐私词，但解压码行本身就需要它，只对这种形态放行。 */
    private fun keepLine(line: String, privacy: List<String>): Boolean {
        if (privacy.none { line.contains(it) }) return true
        return passwordKeywords.any { line.contains(it) } ||
            codeToken.containsMatchIn(line)
    }

    /** 与 Dart 侧取码口径一致：关键词行或其下一行里出现 4–8 位含数字的码。 */
    private fun passwordCodes(lines: List<String>): List<String> {
        val found = mutableListOf<String>()
        for (index in lines.indices) {
            val line = lines[index]
            val previous = if (index == 0) "" else lines[index - 1]
            val qualified = passwordKeywords.any { line.contains(it) } ||
                passwordKeywords.any { previous.contains(it) }
            if (!qualified) continue
            for (match in codeToken.findAll(line)) {
                val code = match.value
                if (!codeDigit.containsMatchIn(code)) continue
                if (!found.contains(code)) found.add(code)
            }
        }
        return found
    }

    private fun render(completed: Boolean) {
        val view = ball ?: return
        view.text = if (completed) "完成" else "码"
        view.textSize = if (completed) 14f else 17f
        view.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (completed) 0xCC1B5E20.toInt() else 0xCC212121.toInt())
        }
    }

    private val passwordKeywords = listOf("解压密码", "解压码", "密码", "口令", "提取码")
    private val codeToken = Regex("(?<![0-9A-Za-z])[A-Za-z0-9]{4,8}(?![0-9A-Za-z])")
    private val codeDigit = Regex("[0-9]")

    private fun toast(message: String) {
        val context = service ?: return
        main.post {
            Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        }
    }
}
