import AppIntents
import Foundation

/// 快捷指令识别失败时把原因交给系统弹窗；成功时不返回 dialog，
/// 否则那个弹窗会一直停在屏幕上等用户点「完成」。
struct CaptureIntentError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

/// 识别完成后交给快捷指令「如果」分支判断的结果值：要不要把 App 打开。
/// 识别到新流水且开关打开时返回「打开」，由快捷指令里的「打开 App」动作直接拉起
/// （无系统确认窗）；否则返回「不打开」。
let captureIntentOpenResult = "打开"
let captureIntentStayResult = "不打开"

struct RecordPaymentScreenshotIntent: AppIntent {
    static var title: LocalizedStringResource = "记录支付截图"
    static var description = IntentDescription(
        "在本机识别快捷指令传入的含有效实付金额截图，并写入待确认队列。"
    )

    /// 识别始终在后台完成。是否打开 App 由返回值交给快捷指令决定：
    /// 「如果结果=打开 → 打开寄己记」。声明为后台意图后不能在 perform() 里
    /// 自行请求前台（那会弹系统确认窗），交给快捷指令自己的「打开 App」动作则没有。
    /// 只有识别出新流水、且「识别后自动打开应用」开关打开时才返回「打开」；
    /// 没识别出结果不打开 App，由系统弹窗说明原因。
    static var openAppWhenRun = false

    @Parameter(title: "截图")
    var image: IntentFile

    @Parameter(title: "来源提示")
    var hint: String?

    @Parameter(title: "截图时间")
    var at: Date?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let capturedAt = at ?? Date()
        let autoOpen = SharedCaptureConsent.autoOpenCaptureReviewAllowed()
        CaptureLog.log(.info, "capture.ios_intent_started", [
            "bytes": image.data.count,
            "imageSha256": CaptureLog.imageHash(image.data),
            "hint": hint ?? "",
            "capturedAt": ISO8601DateFormatter().string(from: capturedAt),
            "autoOpenReview": autoOpen,
        ])
        let outcome = await PageCaptureService.shared.recordScreenshot(
            image.data,
            hint: hint,
            at: capturedAt,
            entry: "shortcut"
        )
        CaptureLog.log(.info, "capture.ios_intent_finished", [
            "accepted": outcome.accepted,
            "duplicate": outcome.duplicate,
            "message": outcome.message,
            "autoOpenReview": autoOpen,
        ])
        if autoOpen {
            guard outcome.accepted && !outcome.duplicate else {
                // 没识别出新流水（被拒 / 重复）：不打开 App，交给系统弹窗说明原因。
                CaptureLog.log(.info, "capture.ios_intent_no_result", [
                    "accepted": outcome.accepted,
                    "duplicate": outcome.duplicate,
                    "message": outcome.message,
                ])
                throw CaptureIntentError(message: outcome.message)
            }
            // 识别到新流水：先落盘交接，App 一激活就打开待入账卡片。
            SharedCaptureReviewHandoff.request(openAutomatically: true)
            CaptureLog.log(.info, "capture.ios_intent_open_requested", [
                "duplicate": outcome.duplicate,
            ])
            return .result(value: captureIntentOpenResult)
        }
        // 开关关着：不打开 App，交给系统通知。
        await CaptureNotificationService.shared.postCapture(
            title: outcome.accepted
                ? (outcome.duplicate ? "截图已收到过" : "截图已识别")
                : "截图未识别",
            body: outcome.accepted ? "打开寄己记确认待入账" : outcome.message,
            txnId: nil
        )
        return .result(value: captureIntentStayResult)
    }
}

struct LogBankSmsIntent: AppIntent {
    static var title: LocalizedStringResource = "记录银行短信"
    static var description = IntentDescription(
        "把短信自动化过滤后的正文写入银行短信待处理队列。"
    )
    static var openAppWhenRun = false

    @Parameter(title: "短信内容")
    var text: String

    @Parameter(title: "发件人")
    var sender: String?

    @Parameter(title: "收到时间")
    var at: Date?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PageCaptureService.shared.recordSms(
            text: text,
            sender: sender,
            at: at ?? Date()
        )
        return .result(
            dialog: IntentDialog(stringLiteral: outcome.message)
        )
    }
}

struct LogAppActivityIntent: AppIntent {
    static var title: LocalizedStringResource = "记录应用活动"
    static var description = IntentDescription(
        "供可选的 App 打开/关闭自动化调用，用于提高截图来源判断准确率。"
    )
    static var openAppWhenRun = false

    @Parameter(title: "应用", default: "")
    var app: String

    @Parameter(title: "活动", default: "open")
    var event: String

    @Parameter(title: "时间")
    var at: Date?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard LocalConsentGate.shareAllowed() else {
            return .result(
                dialog: IntentDialog(stringLiteral: "请先在寄己记内同意隐私政策")
            )
        }
        try CaptureEventStore().appendActivity(
            app: app,
            event: event,
            at: at ?? Date()
        )
        return .result(dialog: IntentDialog(stringLiteral: "已记录应用活动"))
    }
}

struct FlowLedgerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogAppActivityIntent(),
            phrases: [
                "记录\(.applicationName)应用活动",
            ],
            shortTitle: "记录应用活动",
            systemImageName: "clock.arrow.circlepath"
        )
    }
}
