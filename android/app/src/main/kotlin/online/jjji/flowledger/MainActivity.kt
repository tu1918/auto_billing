package online.jjji.flowledger

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import online.jjji.flowledger.capture.CaptureEventsChannel
import online.jjji.flowledger.capture.CaptureLog
import online.jjji.flowledger.capture.CaptureServiceControl
import online.jjji.flowledger.capture.CaptureServiceKind
import online.jjji.flowledger.capture.CaptureStore
import online.jjji.flowledger.capture.DeviceHealthBridge
import online.jjji.flowledger.capture.PageGateWords
import online.jjji.flowledger.capture.PasswordBall
import online.jjji.flowledger.capture.SharedImageCapture
import online.jjji.flowledger.capture.WatcherRegistry
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSavePath: String? = null
    private var pendingNotifyResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingThemePackResult: MethodChannel.Result? = null
    private var pendingBackgroundResult: MethodChannel.Result? = null
    private var pendingBillFileResult: MethodChannel.Result? = null
    private val pendingSmsResults = mutableListOf<MethodChannel.Result>()
    private var captureEvents: CaptureEventsChannel? = null
    private var notifyChannel: MethodChannel? = null
    private var pendingOpenTxnId: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val captureEvents = CaptureEventsChannel(this)
        this.captureEvents = captureEvents
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CAPTURE_EVENTS_CHANNEL,
        ).setStreamHandler(captureEvents)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "flowledger/capture",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(status(queueOf(call)))
                "drain" -> result.success(CaptureStore.drain(this, queueOf(call)))
                "ack" -> {
                    CaptureStore.ack(this, queueOf(call))
                    result.success(null)
                }
                "injectPageWords" -> {
                    val version = call.argument<Int>("version") ?: 0
                    val cancelPrompts =
                        call.argument<List<String>>("cancelPrompts") ?: emptyList()
                    val privacy = call.argument<List<String>>("privacy") ?: emptyList()
                    val rawSources =
                        call.argument<List<Map<String, Any?>>>("sources") ?: emptyList()
                    val sources = rawSources.mapNotNull { raw ->
                        val packageName = raw["package"] as? String
                            ?: return@mapNotNull null
                        PageGateWords.Source(
                            packageName = packageName,
                            label = raw["label"] as? String ?: packageName,
                            activities = raw.strings("activities"),
                            activityHints = raw.strings("hints"),
                            blockedActivityHints = raw.strings("blocked"),
                            allowAnyActivity = raw["allowAny"] as? Boolean ?: false,
                            explicitActivities = raw.strings("explicit"),
                            ocrActivities = raw.strings("ocr"),
                            gatedOcrActivities = raw.strings("ocrGated"),
                        )
                    }
                    PageGateWords.update(
                        this,
                        version,
                        cancelPrompts,
                        privacy,
                        sources,
                    )
                    CaptureLog.log(
                        this,
                        "info",
                        "capture.page_words_injected",
                        mapOf(
                            "version" to version,
                            "sources" to sources.size,
                        ),
                    )
                    result.success(null)
                }
                "logCapture" -> {
                    val event = call.argument<String>("event")
                    val fields = call.argument<Map<String, Any?>>("fields")
                    if (!event.isNullOrBlank()) {
                        CaptureLog.log(this, "info", event, fields ?: emptyMap())
                    }
                    result.success(null)
                }
                "requestPermission" -> {
                    val queue = queueOf(call)
                    if (CaptureServiceControl.requiresRuntimePermission(this, queue)) {
                        requestSmsPermission(result)
                    } else {
                        result.success(
                            CaptureServiceControl.requestPermission(this, queue),
                        )
                    }
                }
                "start" -> {
                    val queue = queueOf(call)
                    CaptureLog.log(
                        this,
                        "info",
                        "capture.start_requested",
                        mapOf("queue" to queue),
                    )
                    result.success(CaptureServiceControl.maintain(this, queue))
                }
                "stop" -> {
                    val queue = queueOf(call)
                    CaptureLog.log(
                        this,
                        "info",
                        "capture.stop_requested",
                        mapOf("queue" to queue),
                    )
                    WatcherRegistry.byId(queue)?.stop(this)
                    result.success(null)
                }
                "setPasswordBall" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val status = PasswordBall.setEnabled(this, enabled)
                    CaptureLog.log(
                        this,
                        "info",
                        "capture.password_ball_switch",
                        mapOf(
                            "enabled" to enabled,
                            "shown" to status["shown"],
                            "reason" to status["reason"],
                        ),
                    )
                    result.success(status)
                }
                "passwordBallEnabled" -> result.success(PasswordBall.isEnabled(this))
                "passwordBallSupported" -> result.success(PasswordBall.isSupported())
                "saveFile" -> saveFile(call.argument<String>("path"), result)
                "shareFile" -> shareFile(call.argument<String>("path"), result)
                "pickFile" -> pickFile(result)
                "pickThemePack" -> pickThemePack(result)
                "pickBackgroundImage" -> pickBackgroundImage(result)
                "pickBillFile" -> pickBillFile(result)
                "pendingSharedBillFiles" ->
                    result.success(BillFileQueue.pending(this))
                "ackSharedBillFiles" -> {
                    val ids = call.argument<List<String>>("ids") ?: emptyList()
                    BillFileQueue.ack(this, ids)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "flowledger/device",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "health" -> result.success(DeviceHealthBridge.health(this))
                "openAccessibilitySettings" ->
                    result.success(DeviceHealthBridge.openAccessibilitySettings(this))
                "openBatteryOptimizationSettings" ->
                    result.success(DeviceHealthBridge.openBatteryOptimizationSettings(this))
                "requestBatteryOptimizationExemption" ->
                    result.success(
                        DeviceHealthBridge.requestBatteryOptimizationExemption(this),
                    )
                "openAutoStartSettings" ->
                    result.success(DeviceHealthBridge.openAutoStartSettings(this))
                "confirmAutoStart" -> {
                    DeviceHealthBridge.confirmAutoStart(this)
                    result.success(null)
                }
                "confirmRecentTaskLocked" -> {
                    DeviceHealthBridge.confirmRecentTaskLocked(this)
                    result.success(null)
                }
                "restartApp" -> {
                    restartApp()
                    result.success(null)
                }
                "openUrl" ->
                    result.success(
                        DeviceHealthBridge.openUrl(this, call.argument<String>("url")),
                    )
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "flowledger/notify",
        ).also { notifyChannel ->
            this.notifyChannel = notifyChannel
            notifyChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(TxnNotifications.status(this))
                    "requestPermission" -> requestNotificationPermission(result)
                    "openSettings" -> {
                        TxnNotifications.openSettings(this)
                        result.success(null)
                    }
                    "notify" -> {
                        val count = call.argument<Int>("count") ?: 0
                        val txnId = call.argument<String>("txnId")
                        result.success(TxnNotifications.notify(this, count, txnId))
                    }
                    "notifyAccountConfirm" -> {
                        val count = call.argument<Int>("count") ?: 0
                        val txnId = call.argument<String>("txnId")
                        result.success(
                            TxnNotifications.notifyAccountConfirmation(this, count, txnId),
                        )
                    }
                    "notifyTransfer" -> {
                        val title = call.argument<String>("title") ?: "微信转账已确认"
                        val body = call.argument<String>("body") ?: ""
                        result.success(TxnNotifications.notifyTransfer(this, title, body))
                    }
                    "notifyBillPassword" -> {
                        val title = call.argument<String>("title") ?: "解压码已识别"
                        val body = call.argument<String>("body") ?: ""
                        result.success(
                            TxnNotifications.notifyBillPassword(this, title, body),
                        )
                    }
                    "notifyCaptureMissed" ->
                        result.success(TxnNotifications.notifyCaptureMissed(this))
                    "pendingTxn" -> {
                        // 冷启动时通知带来的流水 id；取一次就清空，避免重复打开。
                        result.success(pendingOpenTxnId)
                        pendingOpenTxnId = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        BillFileQueue.importIntent(this, intent)
        SharedImageCapture.importIntent(this, intent, referrerPackage())
        captureOpenTxn(intent, dispatch = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        BillFileQueue.importIntent(this, intent)
        SharedImageCapture.importIntent(this, intent, referrerPackage())
        captureOpenTxn(intent, dispatch = true)
    }

    override fun onResume() {
        super.onResume()
        // 厂商清理进程后，NotificationListenerService 可能保留授权但不自动重连。
        CaptureServiceControl.maintain(this, CaptureServiceKind.NOTIFICATION.queue)
    }

    /** 分享来源的包名；系统选择器或 ROM 不给时返回 null，不作为渠道线索。 */
    private fun referrerPackage(): String? = try {
        referrer?.host?.takeIf { it.isNotBlank() }
    } catch (_: Exception) {
        null
    }

    /// 通知带的是流水 id；Activity 已在栈里时推给 Dart，冷启动时留给 Dart 主动取。
    private fun captureOpenTxn(intent: Intent?, dispatch: Boolean) {
        val txnId = intent?.getStringExtra(TxnNotifications.EXTRA_OPEN_TXN)
            ?.trim()
            .orEmpty()
        if (txnId.isEmpty()) return
        intent?.removeExtra(TxnNotifications.EXTRA_OPEN_TXN)
        pendingOpenTxnId = txnId
        if (!dispatch) return
        val channel = notifyChannel ?: return
        // 先清掉 pending，避免热启动时 Dart 从 pending 再打开一次；
        // 推送失败再放回去，下次进前台仍能取到。
        pendingOpenTxnId = null
        channel.invokeMethod("openTxn", txnId, object : MethodChannel.Result {
            override fun success(result: Any?) {}

            override fun error(
                errorCode: String,
                errorMessage: String?,
                errorDetails: Any?,
            ) {
                pendingOpenTxnId = txnId
            }

            override fun notImplemented() {
                pendingOpenTxnId = txnId
            }
        })
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        captureEvents?.detach()
        captureEvents = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestSmsPermission(result: MethodChannel.Result) {
        val queue = CaptureServiceKind.SMS.queue
        if (!CaptureServiceControl.requiresRuntimePermission(this, queue)) {
            result.success(null)
            return
        }
        pendingSmsResults.add(result)
        CaptureServiceControl.requestPermission(this, queue)
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (TxnNotifications.granted(this)) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // 系统级通知被关闭，只能去设置里打开。
            TxnNotifications.openSettings(this)
            result.success(false)
            return
        }
        if (pendingNotifyResult != null) {
            result.error("busy", "已有通知权限请求在进行", null)
            return
        }
        pendingNotifyResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            TXN_NOTIFICATION_REQUEST,
        )
    }

    private fun queueOf(call: MethodCall): String {
        val queue = call.argument<String>("queue") ?: DEFAULT_QUEUE
        return if (queue in QUEUES) queue else DEFAULT_QUEUE
    }

    private fun status(queue: String): Map<String, Any?> =
        CaptureServiceControl.status(this, queue)

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == TXN_NOTIFICATION_REQUEST) {
            pendingNotifyResult?.success(TxnNotifications.granted(this))
            pendingNotifyResult = null
            return
        }
        if (requestCode != CaptureServiceControl.SMS_PERMISSION_REQUEST) return
        val granted =
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
        CaptureLog.log(
            this,
            "info",
            "capture.sms_permission_result",
            mapOf("granted" to granted),
        )
        // 首次启动的权限引导会等这个结果再继续下一项。
        pendingSmsResults.forEach { it.success(null) }
        pendingSmsResults.clear()
    }

    private fun Map<String, Any?>.strings(key: String): List<String> =
        (this[key] as? List<*>)?.filterIsInstance<String>() ?: emptyList()

    private fun shareFile(path: String?, result: MethodChannel.Result) {
        if (path == null) {
            result.error("bad_args", "缺少文件路径", null)
            return
        }
        val source = File(path)
        val root = filesDir.canonicalPath + File.separator
        if (!source.exists() || !source.canonicalPath.startsWith(root)) {
            result.error("bad_path", "只能分享应用私有目录里的文件", null)
            return
        }
        try {
            // FileProvider 只暴露 cache/share，不把私有目录整体交出去。
            val shareDir = File(cacheDir, "share").apply { mkdirs() }
            pruneShareDir(shareDir)
            val target = File(shareDir, source.name)
            source.copyTo(target, overwrite = true)
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                target,
            )
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = if (source.name.endsWith(".zip")) {
                    "application/zip"
                } else {
                    "application/json"
                }
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, source.name)
                clipData = ClipData.newRawUri(source.name, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "分享文件"))
            CaptureLog.log(
                this,
                "info",
                "capture.diagnostics_shared",
                mapOf("bytes" to target.length()),
            )
            result.success(true)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.diagnostics_share_failed",
                mapOf("error" to error.message),
            )
            result.error("share_failed", error.message, null)
        }
    }

    /** 只留最近 5 份分享副本，避免缓存目录越积越大。 */
    private fun pruneShareDir(directory: File) {
        val files = directory.listFiles()
            ?.sortedByDescending { it.lastModified() }
            ?: return
        files.drop(5).forEach { it.delete() }
    }

    private fun saveFile(path: String?, result: MethodChannel.Result) {        if (path == null) {
            result.error("bad_args", "缺少文件路径", null)
            return
        }
        val source = File(path)
        val root = filesDir.canonicalPath + File.separator
        if (!source.exists() || !source.canonicalPath.startsWith(root)) {
            result.error("bad_path", "只能导出应用私有目录里的文件", null)
            return
        }
        if (pendingSaveResult != null) {
            result.error("busy", "已有导出操作在进行", null)
            return
        }

        pendingSaveResult = result
        pendingSavePath = source.absolutePath
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, source.name)
        }
        try {
            startActivityForResult(intent, SAVE_FILE_REQUEST)
        } catch (error: Exception) {
            pendingSaveResult = null
            pendingSavePath = null
            result.error("save_failed", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PICK_FILE_REQUEST) {
            finishPickFile(resultCode, data)
            return
        }
        if (requestCode == PICK_THEME_PACK_REQUEST) {
            finishPickThemePack(resultCode, data)
            return
        }
        if (requestCode == PICK_BACKGROUND_REQUEST) {
            finishPickBackgroundImage(resultCode, data)
            return
        }
        if (requestCode == PICK_BILL_FILE_REQUEST) {
            finishPickBillFile(resultCode, data)
            return
        }
        if (requestCode != SAVE_FILE_REQUEST) return

        val result = pendingSaveResult ?: return
        val sourcePath = pendingSavePath
        pendingSaveResult = null
        pendingSavePath = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || sourcePath == null) {
            result.success(false)
            return
        }

        try {
            val bytes = File(sourcePath).readBytes()
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("无法打开目标文件")
            CaptureLog.log(
                this,
                "info",
                "capture.diagnostics_saved",
                mapOf("bytes" to bytes.size),
            )
            result.success(true)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "error",
                "capture.diagnostics_save_failed",
                mapOf("error" to error.message),
            )
            result.error("save_failed", error.message, null)
        }
    }

    /// 导入页面适配文件：只读用户选中的 JSON，不改动系统里的原文件。
    private fun pickFile(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "已有导入操作在进行", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/json", "text/plain", "application/octet-stream"),
            )
        }
        try {
            startActivityForResult(intent, PICK_FILE_REQUEST)
        } catch (error: Exception) {
            pendingPickResult = null
            result.error("pick_failed", error.message, null)
        }
    }

    /// 导入主题包：zip 里可以带字体文件，JSON 仍然兼容。
    private fun pickThemePack(result: MethodChannel.Result) {
        if (pendingThemePackResult != null) {
            result.error("busy", "已有导入操作在进行", null)
            return
        }
        pendingThemePackResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "application/zip",
                    "application/x-zip-compressed",
                    "application/json",
                    "text/plain",
                    "application/octet-stream",
                ),
            )
        }
        try {
            startActivityForResult(intent, PICK_THEME_PACK_REQUEST)
        } catch (error: Exception) {
            pendingThemePackResult = null
            result.error("pick_failed", error.message, null)
        }
    }

    /// 主题背景图：只接受图片，本机读取上限 4MB。
    private fun pickBackgroundImage(result: MethodChannel.Result) {
        if (pendingBackgroundResult != null) {
            result.error("busy", "已有图片选择在进行", null)
            return
        }
        pendingBackgroundResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("image/png", "image/jpeg", "image/webp"),
            )
        }
        try {
            startActivityForResult(intent, PICK_BACKGROUND_REQUEST)
        } catch (error: Exception) {
            pendingBackgroundResult = null
            result.error("pick_failed", error.message, null)
        }
    }

    /** 文件管理器直接选账单；与系统分享共用 Dart 侧的识别与解析链路。 */
    private fun pickBillFile(result: MethodChannel.Result) {
        if (pendingBillFileResult != null) {
            result.error("busy", "已有文件选择在进行", null)
            return
        }
        pendingBillFileResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "application/zip",
                    "application/x-zip",
                    "application/x-zip-compressed",
                    "text/csv",
                    "text/x-csv",
                    "application/csv",
                    "text/comma-separated-values",
                    "text/plain",
                    "application/vnd.ms-excel",
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    "application/pdf",
                    "application/octet-stream",
                ),
            )
        }
        try {
            startActivityForResult(intent, PICK_BILL_FILE_REQUEST)
        } catch (error: Exception) {
            pendingBillFileResult = null
            result.error("pick_failed", error.message, null)
        }
    }

    private fun finishPickBackgroundImage(resultCode: Int, data: Intent?) {
        val result = pendingBackgroundResult ?: return
        pendingBackgroundResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                var total = 0
                while (true) {
                    val read = stream.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_BACKGROUND_BYTES) {
                        throw IllegalStateException("背景图超过 4MB")
                    }
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            } ?: throw IllegalStateException("无法读取文件")
            CaptureLog.log(
                this,
                "info",
                "capture.theme_background_picked",
                mapOf("bytes" to bytes.size),
            )
            result.success(bytes)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "warning",
                "capture.theme_background_pick_failed",
                mapOf("error" to error.message),
            )
            result.error("pick_failed", error.message, null)
        }
    }

    private fun finishPickBillFile(resultCode: Int, data: Intent?) {
        val result = pendingBillFileResult ?: return
        pendingBillFileResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val name =
                contentResolver.query(
                    uri,
                    arrayOf(OpenableColumns.DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (!cursor.moveToFirst()) return@use null
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column >= 0) cursor.getString(column) else null
                } ?: uri.lastPathSegment ?: "bill"
            val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                var total = 0
                while (true) {
                    val read = stream.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_BILL_FILE_BYTES) {
                        throw IllegalStateException("账单文件超过 32MB")
                    }
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            } ?: throw IllegalStateException("无法读取账单文件")
            result.success(
                mapOf(
                    "id" to java.util.UUID.randomUUID().toString(),
                    "fileName" to name,
                    "receivedAtMs" to System.currentTimeMillis(),
                    "bytes" to bytes,
                ),
            )
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "warning",
                "bill.file_pick_failed",
                mapOf("error" to error.message),
            )
            result.error("pick_failed", error.message, null)
        }
    }

    private fun finishPickThemePack(resultCode: Int, data: Intent?) {
        val result = pendingThemePackResult ?: return
        pendingThemePackResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                var total = 0
                while (true) {
                    val read = stream.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_THEME_PACK_BYTES) {
                        throw IllegalStateException("主题包超过 12MB")
                    }
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            } ?: throw IllegalStateException("无法读取文件")
            CaptureLog.log(
                this,
                "info",
                "capture.theme_pack_picked",
                mapOf("bytes" to bytes.size),
            )
            result.success(bytes)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "warning",
                "capture.theme_pack_pick_failed",
                mapOf("error" to error.message),
            )
            result.error("pick_failed", error.message, null)
        }
    }

    private fun finishPickFile(resultCode: Int, data: Intent?) {
        val result = pendingPickResult ?: return
        pendingPickResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val text = contentResolver.openInputStream(uri)?.use { stream ->
                stream.bufferedReader(Charsets.UTF_8).use { reader ->
                    // 适配文件上限 64KB，读多一字节用来判断超限。
                    val buffer = CharArray(MAX_EXTENSION_CHARS + 1)
                    var length = 0
                    while (length < buffer.size) {
                        val read = reader.read(buffer, length, buffer.size - length)
                        if (read < 0) break
                        length += read
                    }
                    if (length > MAX_EXTENSION_CHARS) {
                        throw IllegalStateException("文件超过 64KB")
                    }
                    String(buffer, 0, length)
                }
            } ?: throw IllegalStateException("无法读取文件")
            CaptureLog.log(
                this,
                "info",
                "capture.page_extension_picked",
                mapOf("chars" to text.length),
            )
            result.success(text)
        } catch (error: Exception) {
            CaptureLog.log(
                this,
                "warning",
                "capture.page_extension_pick_failed",
                mapOf("error" to error.message),
            )
            result.error("pick_failed", error.message, null)
        }
    }

    /// 页面适配文件只在启动时加载。先挂一个延时启动自己的闹钟，再结束进程，
    /// 这样新进程会重新读取文件并重新注入放行规则。
    private fun restartApp() {
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        }
        val pending = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val alarm = getSystemService(ALARM_SERVICE) as AlarmManager
        alarm.set(AlarmManager.RTC, System.currentTimeMillis() + 500, pending)
        finishAffinity()
        Process.killProcess(Process.myPid())
    }

    private companion object {
        const val SAVE_FILE_REQUEST = 1002
        const val PICK_FILE_REQUEST = 1004
        const val PICK_THEME_PACK_REQUEST = 1005
        const val PICK_BACKGROUND_REQUEST = 1006
        const val PICK_BILL_FILE_REQUEST = 1007
        const val MAX_EXTENSION_CHARS = 64 * 1024
        const val MAX_THEME_PACK_BYTES = 12 * 1024 * 1024
        const val MAX_BACKGROUND_BYTES = 4 * 1024 * 1024
        const val MAX_BILL_FILE_BYTES = 32 * 1024 * 1024
        const val TXN_NOTIFICATION_REQUEST = 1003
        const val DEFAULT_QUEUE = "notify"
        const val CAPTURE_EVENTS_CHANNEL = "flowledger/capture_events"
        val QUEUES = setOf("notify", "sms", "page")
    }
}
