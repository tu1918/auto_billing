import AppIntents
import Foundation

struct RecordPaymentScreenshotIntent: AppIntent {
    static var title: LocalizedStringResource = "记录支付截图"
    static var description = IntentDescription(
        "在本机识别快捷指令传入的单笔支付成功截图，并写入待确认队列。"
    )
    static var openAppWhenRun = false

    @Parameter(title: "截图")
    var image: IntentFile

    @Parameter(title: "来源提示")
    var hint: String?

    @Parameter(title: "截图时间")
    var at: Date?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        CaptureLog.log(.info, "capture.ios_intent_started", [
            "bytes": image.data.count,
            "imageSha256": CaptureLog.imageHash(image.data),
            "hint": hint ?? "",
            "capturedAt": ISO8601DateFormatter().string(from: at ?? Date()),
        ])
        let outcome = await PageCaptureService.shared.recordScreenshot(
            image.data,
            hint: hint,
            at: at ?? Date(),
            entry: "shortcut"
        )
        CaptureLog.log(.info, "capture.ios_intent_finished", [
            "accepted": outcome.accepted,
            "duplicate": outcome.duplicate,
            "message": outcome.message,
        ])
        return .result(
            dialog: IntentDialog(stringLiteral: outcome.message)
        )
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
