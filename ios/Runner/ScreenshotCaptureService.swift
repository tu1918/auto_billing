import CryptoKit
import Foundation
import UIKit
import UserNotifications

struct CaptureOutcome {
    let accepted: Bool
    let duplicate: Bool
    let message: String
    let requiresConsent: Bool

    init(
        accepted: Bool,
        duplicate: Bool,
        message: String,
        requiresConsent: Bool = false
    ) {
        self.accepted = accepted
        self.duplicate = duplicate
        self.message = message
        self.requiresConsent = requiresConsent
    }
}

enum LocalConsentGate {
    static func pageOcrAllowed() -> Bool {
        let state = load()
        return state.granted && state.pageRead && state.pageOcr
    }

    static func shareAllowed() -> Bool {
        load().granted
    }

    private static func load() -> ConsentState {
        guard let support = applicationSupportURL else {
            return ConsentState(granted: false, pageRead: false, pageOcr: false)
        }
        let url = support.appendingPathComponent("privacy_consent.json")
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let json = raw as? [String: Any] else {
            return ConsentState(granted: false, pageRead: false, pageOcr: false)
        }
        let policy = json["policyVersion"] as? String ?? ""
        return ConsentState(
            granted: json["granted"] as? Bool == true && !policy.isEmpty,
            pageRead: json["pageRead"] as? Bool == true,
            pageOcr: json["pageOcr"] as? Bool == true
        )
    }

    private static var applicationSupportURL: URL? {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first
    }

    private struct ConsentState {
        let granted: Bool
        let pageRead: Bool
        let pageOcr: Bool
    }
}

final class PageCaptureService {
    static let shared = PageCaptureService()

    private let store = CaptureEventStore()
    private let recognizer = VisionTextRecognizer()

    func recordScreenshot(
        _ data: Data,
        hint: String? = nil,
        at: Date = Date(),
        entry: String = "shortcut"
    ) async -> CaptureOutcome {
        let traceId = UUID().uuidString
        let imageHash = CaptureLog.imageHash(data)
        CaptureLog.log(.info, "capture.ios_recognize_started", [
            "entry": entry,
            "traceId": traceId,
            "bytes": data.count,
            "hint": hint ?? "",
            "imageSha256": imageHash,
            "capturedAt": ISO8601DateFormatter().string(from: at),
        ])
        guard LocalConsentGate.pageOcrAllowed() else {
            CaptureLog.log(.warning, "capture.ios_consent_rejected", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
            ])
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: CaptureError.consentRequired.localizedDescription,
                requiresConsent: true
            )
        }
        guard let rules = PageWordRules.loadFromBundle() else {
            CaptureLog.log(.error, "capture.ios_rules_unavailable", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
                "rulesVersion": nil,
            ])
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: CaptureError.rulesUnavailable.localizedDescription
            )
        }
        CaptureLog.log(.debug, "capture.ios_rules_loaded", [
            "entry": entry,
            "traceId": traceId,
            "rulesVersion": rules.version,
        ])
        do {
            let ocrStartedAt = Date()
            let lines = try recognizer.recognize(imageData: data)
            CaptureLog.log(.info, "capture.ios_ocr_finished", [
                "entry": entry,
                "traceId": traceId,
                "durationMs": Int(Date().timeIntervalSince(ocrStartedAt) * 1_000),
                "lineCount": lines.count,
                "imageSha256": imageHash,
                "payload": lines.joined(separator: "\n"),
            ])
            // 用户主动提交的截图（分享扩展 / 快捷指令 / 相册导入）只在本机识别，
            // 不因出现「密码 / 验证码」整条丢弃。
            let decision = PageIngressGuard.inspect(
                lines: lines,
                rules: rules,
                enforcePrivacyWords: false
            )
            CaptureLog.log(
                decision.allowed ? .info : .warning,
                "capture.ios_filter_finished",
                [
                    "entry": entry,
                    "traceId": traceId,
                    "accepted": decision.allowed,
                    "reason": decision.reason.map(String.init(describing:)) ?? "",
                    "payload": decision.payload,
                    "imageSha256": imageHash,
                ]
            )
            guard decision.allowed else {
                let message = rejectionMessage(decision.reason)
                return CaptureOutcome(
                    accepted: false,
                    duplicate: false,
                    message: message
                )
            }
            let evidence = PaidAmountEvidence.inspect(lines: lines)
            guard evidence.recognized else {
                CaptureLog.log(.warning, "capture.ios_paid_amount_missing", [
                    "entry": entry,
                    "traceId": traceId,
                    "imageSha256": imageHash,
                    "message": evidence.message,
                ])
                return CaptureOutcome(
                    accepted: false,
                    duplicate: false,
                    message: evidence.message
                )
            }
            let formatter = ISO8601DateFormatter()
            let explicitHint = (hint ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // 来源提示优先；没填时用「记录应用活动」留下的前台 App，
            // 两者都作为线索交给 Dart 的来源判断，不在这里定死渠道。
            let activityHint = SharedActivityHint.recentApp(before: at) ?? ""
            CaptureLog.log(.info, "capture.ios_source_hint", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
                "explicitHint": explicitHint,
                "activityHint": activityHint,
            ])
            let url = try store.enqueue(
                captureSource: "page",
                payload: decision.payload,
                occurredAt: at,
                meta: [
                    "package": "ios.manual",
                    "sourceHint": explicitHint,
                    "activityHint": activityHint,
                    "entry": entry,
                    "manual": "true",
                    "capturedAt": formatter.string(from: at),
                    "imageSha256": imageHash,
                    "traceId": traceId,
                    "enrichment": "false",
                    "truncated": "false",
                ]
            )
            if url == nil {
                CaptureLog.log(.warning, "capture.ios_event_duplicate", [
                    "entry": entry,
                    "traceId": traceId,
                    "imageSha256": imageHash,
                ])
                return CaptureOutcome(
                    accepted: true,
                    duplicate: true,
                    message: "这张截图已收到过"
                )
            }
            CaptureLog.log(.info, "capture.ios_event_enqueued", [
                "entry": entry,
                "traceId": traceId,
                "eventFile": url?.path ?? "",
                "imageSha256": imageHash,
                "payload": decision.payload,
            ])
            CaptureLog.log(.info, "capture.ios_recognize_finished", [
                "entry": entry,
                "traceId": traceId,
                "accepted": true,
                "duplicate": false,
            ])
            return CaptureOutcome(
                accepted: true,
                duplicate: false,
                message: evidence.message
            )
        } catch {
            CaptureLog.log(.error, "capture.ios_recognize_failed", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
                "error": error.localizedDescription,
            ])
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: error.localizedDescription
            )
        }
    }

    func recordSms(
        text: String,
        sender: String?,
        at: Date = Date()
    ) async -> CaptureOutcome {
        guard LocalConsentGate.shareAllowed() else {
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: "请先在 App 内同意隐私政策"
            )
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: "短信内容为空"
            )
        }
        do {
            _ = try store.enqueue(
                captureSource: "bankSms",
                payload: trimmed,
                occurredAt: at,
                meta: [
                    "sender": sender ?? "",
                    "capturedAt": ISO8601DateFormatter().string(from: at),
                ]
            )
            return CaptureOutcome(
                accepted: true,
                duplicate: false,
                message: "短信已收到，打开 App 后处理"
            )
        } catch {
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: error.localizedDescription
            )
        }
    }

    private func rejectionMessage(_ reason: PageIngressReason?) -> String {
        switch reason {
        case .privacy: return "检测到密码或验证码，已丢弃"
        case .tooLarge: return "页面文字过多，已忽略"
        case .empty: return "截图里没有可识别文字"
        case nil: return "未记录"
        }
    }
}

final class CaptureNotificationService {
    static let shared = CaptureNotificationService()
    private let center = UNUserNotificationCenter.current()

    func postCapture(title: String, body: String, txnId: String?) async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else {
            CaptureLog.log(.warning, "capture.ios_notify_unavailable", [
                "authorizationStatus": settings.authorizationStatus.rawValue,
                "title": title,
            ])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let txnId, !txnId.isEmpty {
            content.userInfo = ["txnId": txnId]
        }
        let request = UNNotificationRequest(
            identifier: "flowledger-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            CaptureLog.log(.info, "capture.ios_notify_posted", [
                "title": title,
                "txnId": txnId ?? "",
            ])
        } catch {
            CaptureLog.log(.warning, "capture.ios_notify_failed", [
                "title": title,
                "txnId": txnId ?? "",
                "error": error.localizedDescription,
            ])
        }
    }
}
