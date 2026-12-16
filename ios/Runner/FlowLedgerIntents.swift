import AppIntents
import Foundation

/// 快捷指令识别失败时把原因交给系统弹窗；成功时不返回 dialog，
/// 否则那个弹窗会一直停在屏幕上等用户点「完成」。
struct CaptureIntentError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

struct RecordPaymentScreenshotIntent: AppIntent {
    static var title: LocalizedStringResource = "记录支付截图"
    static var description = IntentDescription(
        "在本机识别快捷指令传入的单笔支付成功截图，并写入待确认队列。"
    )

    /// 识别结果要交给用户确认，所以 App 必须回到前台；这个值只能是编译期
    /// 字面量，AppIntents 元数据不接受运行时条件。是否直接跳进待入账卡片
    /// 仍由「识别后自动打开应用」开关决定，与分享扩展复用同一份设置。
    static var openAppWhenRun = true

    @Parameter(title: "截图")
    var image: IntentFile

    @Parameter(title: "来源提示")
    var hint: String?

    @Parameter(title: "截图时间")
    var at: Date?

    func perform() async throws -> some IntentResult {
        let capturedAt = at ?? Date()
        let autoOpen = SharedCaptureConsent.autoOpenCaptureReviewAllowed()
        CaptureLog.log(.info, "capture.ios_intent_started", [
            "bytes": image.data.count,
            "imageSha256": CaptureLog.imageHash(image.data),
            "hint": hint ?? "",
            "capturedAt": ISO8601DateFormatter().string(from: capturedAt),
            "autoOpenReview": autoOpen,
        ])
        if autoOpen {
            // 先写交接再识别：App 可能因为 openAppWhenRun 在识别完成前就
            // 回到前台，先落盘可以保证那次回前台一定能消费到跳转请求。
            SharedCaptureReviewHandoff.request(openAutomatically: true)
        }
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
        guard outcome.accepted else {
            if autoOpen { SharedCaptureReviewHandoff.cancel() }
            throw CaptureIntentError(message: outcome.message)
        }
        if autoOpen {
            // 与分享扩展共用同一条交接：App 回前台后由 Dart 消费并打开
            // 待入账卡片。识别可能晚于回前台完成，主页还会在采集提交后
            // 再消费一次，避免启动竞态吃掉这次跳转。
            CaptureLog.log(.info, "capture.ios_intent_review_requested", [
                "duplicate": outcome.duplicate,
            ])
        } else {
            await CaptureNotificationService.shared.postCapture(
                title: "截图已收到",
                body: "打开寄己记确认待入账",
                txnId: nil
            )
        }
        return .result()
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
