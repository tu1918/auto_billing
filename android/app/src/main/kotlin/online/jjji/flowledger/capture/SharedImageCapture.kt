package online.jjji.flowledger.capture

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors

/**
 * 用户从系统分享面板送进来的支付截图：解码 → 本机中文 OCR → 按 iOS 分享扩展
 * 的同一份约定入队（`page` 事件 + `manual=true` + 来源线索），语义解析全在 Dart。
 *
 * 与 [BillFileQueue] 分开：那边收的是账单文件（csv/xlsx/pdf/zip），这边只收图片。
 * 图片本身不落盘，识别完就回收，队列里只有文字行与元数据。
 *
 * 触发层只做技术守卫——整体同意、大小、解码、隐私词、空行、短窗口重复图片；
 * 「是不是支付页」不在这里判断。这条入口是用户主动触发的，因此只看整体隐私同意，
 * 不受 `pageRead` / `pageOcr` 两个后台采集开关管辖（那两个只管无障碍页面采集）。
 */
object SharedImageCapture {
    private const val TAG = "FlowLedgerShare"

    /** 与 iOS 的 `ios.manual` 对应：用户主动提交，没有前台包名可用。 */
    const val SOURCE_KEY = "android.share"

    /** 与 [BillFileQueue] 的 MAX_FILES 对齐：一次最多收 5 张，多出来的忽略。 */
    private const val MAX_IMAGES = 5
    private const val MAX_BYTES = 20 * 1024 * 1024
    /**
     * 解码后的像素上限，约 64MB ARGB_8888。inSampleSize 只能是 2 的幂，按边长设阈值
     * 会把 1440x3200、1148x2492 这类截图整张砍半，OCR 精度反而更差；按像素总量卡
     * 内存，手机截图一律保持原分辨率，只有超大相册图才降采样。
     */
    private const val MAX_PIXELS = 16_000_000
    private const val MAX_LINES = 200

    /** 同一张图短窗口内重复分享只识别一次；窗口外允许用户重新提交。 */
    private const val DEDUPE_WINDOW_MS = 10 * 60 * 1000L
    private const val DEDUPE_MAX_ENTRIES = 64

    /** 冷启动时 Dart 可能还没注入页面规则；等注入，不要放宽隐私词过滤。 */
    private const val RULES_WAIT_MS = 5_000L
    private const val RULES_POLL_MS = 250L

    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "flowledger-share-image").apply {
            isDaemon = true
            // 线程挂掉会带走整个进程，只记日志不外抛。
            setUncaughtExceptionHandler { thread, error ->
                Log.e(TAG, "uncaught in ${thread.name}", error)
            }
        }
    }

    private val recentHashes = LinkedHashMap<String, Long>()

    /**
     * 接收一次分享 Intent，返回交给识别流程的图片数（0 表示这条 Intent 与图片无关）。
     * 识别是异步的，入队结果只写 `capture.log`。
     */
    fun importIntent(context: Context, intent: Intent?, referrer: String? = null): Int {
        if (intent == null) return 0
        if (intent.action != Intent.ACTION_SEND &&
            intent.action != Intent.ACTION_SEND_MULTIPLE
        ) {
            return 0
        }
        if (!isImageShare(intent)) return 0
        val app = context.applicationContext
        if (!PrivacyGate.granted(app)) {
            CaptureLog.log(app, "info", "capture.share_image_blocked_no_consent", emptyMap())
            return 0
        }
        val uris = imageUris(intent).distinct().take(MAX_IMAGES)
        if (uris.isEmpty()) return 0
        val traceId = UUID.randomUUID().toString()
        executor.execute {
            // 分享来源本身是已登记的采集 App（微信/支付宝直接分享）时才是有效线索；
            // 从相册、文件管理器分享时留空，渠道交给 Dart 按页面文字判断。
            // 规则可能只在磁盘上，load 放在本线程，不在主线程读 SharedPreferences。
            PageGateWords.load(app)
            val hint = referrer?.takeIf { PageGateWords.acceptsPackage(it) }
            for ((index, uri) in uris.withIndex()) {
                try {
                    handle(app, uri, hint, traceId, index)
                } catch (error: Exception) {
                    CaptureLog.log(
                        app,
                        "error",
                        "capture.share_image",
                        mapOf(
                            "ok" to false,
                            "index" to index,
                            "traceId" to traceId,
                            "error" to error.javaClass.simpleName + ":" + error.message,
                        ),
                    )
                }
            }
        }
        return uris.size
    }

    /** 便宜的预筛；每个 URI 还会用 ContentResolver 的真实 mime 再判一次。 */
    fun isImageShare(intent: Intent): Boolean {
        if (isImageMime(intent.type)) return true
        val clip = intent.clipData ?: return false
        for (index in 0 until clip.description.mimeTypeCount) {
            if (isImageMime(clip.description.getMimeType(index))) return true
        }
        return false
    }

    fun isImageMime(type: String?): Boolean =
        type?.lowercase(Locale.US)?.startsWith("image/") == true

    /** clipData 优先（SEND_MULTIPLE 也走它），再退回 EXTRA_STREAM。 */
    fun imageUris(intent: Intent): List<Uri> {
        val uris = mutableListOf<Uri>()
        val clip = intent.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let(uris::add)
            }
        }
        if (uris.isEmpty()) {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let(uris::addAll)
        }
        if (uris.isEmpty()) {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(uris::add)
        }
        return uris
    }

    /** 按像素总量 [maxPixels] 算 inSampleSize（只能是 2 的幂）；不放大，1 表示原尺寸。 */
    fun sampleSizeFor(width: Int, height: Int, maxPixels: Int): Int {
        if (width <= 0 || height <= 0 || maxPixels <= 0) return 1
        var sample = 1L
        while (width.toLong() * height.toLong() / (sample * sample) > maxPixels) {
            sample *= 2
        }
        return sample.toInt()
    }

    private fun handle(
        context: Context,
        uri: Uri,
        hint: String?,
        traceId: String,
        index: Int,
    ) {
        val mime = context.contentResolver.getType(uri)
        if (!isImageMime(mime)) {
            CaptureLog.log(
                context,
                "info",
                "capture.share_image",
                mapOf("ok" to false, "index" to index, "traceId" to traceId, "reason" to "not_image"),
            )
            return
        }
        val bytes = readBytes(context, uri, traceId, index) ?: return
        val hash = sha256(bytes)
        if (isDuplicate(hash)) {
            CaptureLog.log(
                context,
                "info",
                "capture.share_image",
                mapOf(
                    "ok" to true,
                    "used" to false,
                    "index" to index,
                    "traceId" to traceId,
                    "imageSha256" to hash,
                    "reason" to "duplicate",
                ),
            )
            return
        }
        val bitmap = decode(bytes)
        if (bitmap == null) {
            CaptureLog.log(
                context,
                "info",
                "capture.share_image",
                mapOf(
                    "ok" to false,
                    "index" to index,
                    "traceId" to traceId,
                    "imageSha256" to hash,
                    "reason" to "decode_failed",
                ),
            )
            return
        }
        // 冷启动时 Dart 可能还没注入页面规则。在本线程等，不占用 OCR 线程——
        // 那条线程同时服务无障碍页面采集的截图识别。
        val rules = awaitRules(context)
        if (rules == null) {
            bitmap.recycle()
            CaptureLog.log(
                context,
                "warning",
                "capture.share_image",
                mapOf(
                    "ok" to true,
                    "used" to false,
                    "index" to index,
                    "traceId" to traceId,
                    "imageSha256" to hash,
                    "reason" to "no_rules",
                ),
            )
            return
        }
        remember(hash)
        PageOcr.recognizeShared(bitmap, "share|$hash") { lines, error ->
            onLines(context, rules.privacy, lines, error, hash, hint, traceId, index)
        }
    }

    private fun onLines(
        context: Context,
        privacy: List<String>,
        rawLines: List<String>,
        error: String?,
        hash: String,
        hint: String?,
        traceId: String,
        index: Int,
    ) {
        if (error != null) {
            CaptureLog.log(
                context,
                "info",
                "capture.share_image",
                mapOf(
                    "ok" to false,
                    "index" to index,
                    "traceId" to traceId,
                    "imageSha256" to hash,
                    "error" to error,
                ),
            )
            return
        }
        val lines = rawLines.asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .filter { line -> privacy.none { line.contains(it) } }
            .distinct()
            .take(MAX_LINES)
            .toList()
        val reason = PageIngressGate.rejectReason(
            editable = false,
            truncated = false,
            lines = lines,
            privacyWords = privacy,
        ) ?: "empty".takeIf { lines.isEmpty() }
        if (reason != null) {
            CaptureLog.log(
                context,
                "info",
                "capture.share_image",
                mapOf(
                    "ok" to true,
                    "used" to false,
                    "index" to index,
                    "traceId" to traceId,
                    "imageSha256" to hash,
                    "lines" to lines.size,
                    "reason" to reason,
                ),
            )
            return
        }
        val now = System.currentTimeMillis()
        CaptureLog.log(
            context,
            "info",
            "capture.share_image",
            mapOf(
                "ok" to true,
                "used" to true,
                "index" to index,
                "traceId" to traceId,
                "imageSha256" to hash,
                "lines" to lines.size,
                "chars" to lines.sumOf { it.length },
            ),
        )
        // 走页面采集同一个队列与来源标识，Dart 侧不需要新增通道。
        PageWatcher.enqueue(
            context = context,
            kind = "page",
            payload = lines.joinToString("\n"),
            occurredAtMs = now,
            meta = mapOf(
                "package" to SOURCE_KEY,
                "sourceHint" to "",
                "activityHint" to hint,
                "entry" to "share",
                "manual" to "true",
                "ocr" to "true",
                "capturedAt" to iso8601(now),
                "imageSha256" to hash,
                "traceId" to traceId,
                "enrichment" to "false",
                "truncated" to "false",
            ),
        )
    }

    private fun readBytes(context: Context, uri: Uri, traceId: String, index: Int): ByteArray? {
        return try {
            context.contentResolver.openInputStream(uri)?.use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                var total = 0
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_BYTES) throw IOException("图片超过 20MB")
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            }?.takeIf { it.isNotEmpty() }
        } catch (error: Exception) {
            CaptureLog.log(
                context,
                "info",
                "capture.share_image",
                mapOf(
                    "ok" to false,
                    "index" to index,
                    "traceId" to traceId,
                    "reason" to "read_failed",
                    "error" to error.javaClass.simpleName,
                ),
            )
            null
        }
    }

    /** 先只读尺寸算降采样，避免把超大截图整张解进内存。 */
    private fun decode(bytes: ByteArray): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val options = BitmapFactory.Options().apply {
            inSampleSize = sampleSizeFor(bounds.outWidth, bounds.outHeight, MAX_PIXELS)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }

    private fun sha256(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return digest.joinToString("") { "%02x".format(it) }
    }

    private fun isDuplicate(hash: String): Boolean = synchronized(recentHashes) {
        val now = System.currentTimeMillis()
        val iterator = recentHashes.entries.iterator()
        while (iterator.hasNext()) {
            if (now - iterator.next().value > DEDUPE_WINDOW_MS) iterator.remove()
        }
        recentHashes.containsKey(hash)
    }

    private fun remember(hash: String) = synchronized(recentHashes) {
        recentHashes[hash] = System.currentTimeMillis()
        while (recentHashes.size > DEDUPE_MAX_ENTRIES) {
            val oldest = recentHashes.entries.minByOrNull { it.value }?.key ?: break
            recentHashes.remove(oldest)
        }
    }

    private fun awaitRules(context: Context): PageGateWords.Rules? {
        PageGateWords.load(context)
        PageGateWords.current?.let { return it }
        val deadline = System.currentTimeMillis() + RULES_WAIT_MS
        while (System.currentTimeMillis() < deadline) {
            try {
                Thread.sleep(RULES_POLL_MS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return PageGateWords.current
            }
            PageGateWords.load(context)
            PageGateWords.current?.let { return it }
        }
        return null
    }

    private fun iso8601(milliseconds: Long): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
            .apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
            .format(Date(milliseconds))
}
