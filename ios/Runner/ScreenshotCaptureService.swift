import CryptoKit
import Foundation
import UIKit
import UserNotifications
import Vision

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

final class VisionTextRecognizer {
    func recognize(imageData: Data) throws -> [String] {
        guard let image = UIImage(data: imageData),
              let cgImage = image.cgImage else {
            throw CaptureError.invalidImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: cgImageOrientation(image.imageOrientation),
            options: [:]
        )
        try handler.perform([request])

        let observations = request.results ?? []
        let lines: [TextLine] = observations.compactMap {
            observation -> TextLine? in
            guard let candidate = observation.topCandidates(1).first else {
                return nil
            }
            return TextLine(
                text: candidate.string,
                box: observation.boundingBox
            )
        }
        return lines.sorted { left, right in
            let yDelta = left.box.midY - right.box.midY
            if abs(yDelta) > 0.012 { return yDelta > 0 }
            return left.box.minX < right.box.minX
        }.map(\.text)
    }

    private func cgImageOrientation(
        _ orientation: UIImage.Orientation
    ) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    private struct TextLine {
        let text: String
        let box: CGRect
    }
}

enum CaptureError: LocalizedError {
    case invalidImage
    case consentRequired
    case rulesUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidImage: return "截图无法读取"
        case .consentRequired: return "请先在 App 内同意隐私政策并开启截图识别"
        case .rulesUnavailable: return "页面识别词表未加载"
        }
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
            let decision = PageCaptureLogic.decide(
                lines: lines,
                hint: hint,
                rules: rules
            )
            CaptureLog.log(
                decision.accepted ? .info : .warning,
                "capture.ios_filter_finished",
                [
                    "entry": entry,
                    "traceId": traceId,
                    "accepted": decision.accepted,
                    "reason": decision.reason?.rawValue ?? "",
                    "pageKind": decision.pageKind,
                    "hintConfidence": decision.hintConfidence,
                    "payload": decision.payload,
                    "imageSha256": imageHash,
                ]
            )
            guard decision.accepted else {
                let message = rejectionMessage(decision.reason)
                await CaptureNotificationService.shared.postCapture(
                    title: "截图未记录",
                    body: message,
                    txnId: nil
                )
                return CaptureOutcome(
                    accepted: false,
                    duplicate: false,
                    message: message
                )
            }
            let formatter = ISO8601DateFormatter()
            let url = try store.enqueue(
                captureSource: decision.captureSource,
                payload: decision.payload,
                occurredAt: at,
                meta: [
                    "package": decision.sourceKey,
                    "pageKind": decision.pageKind,
                    "sourceHint": (hint ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    "manual": "true",
                    "hintConfidence": decision.hintConfidence,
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
                    "pageKind": decision.pageKind,
                ])
                return CaptureOutcome(
                    accepted: true,
                    duplicate: true,
                    message: "这张截图已记录过，没有重复入账"
                )
            }
            CaptureLog.log(.info, "capture.ios_event_enqueued", [
                "entry": entry,
                "traceId": traceId,
                "eventFile": url?.path ?? "",
                "pageKind": decision.pageKind,
                "imageSha256": imageHash,
                "payload": decision.payload,
            ])
            await CaptureNotificationService.shared.postCapture(
                title: "流水已记录",
                body: "已记录 1 笔，待确认",
                txnId: nil
            )
            CaptureLog.log(.info, "capture.ios_recognize_finished", [
                "entry": entry,
                "traceId": traceId,
                "accepted": true,
                "duplicate": false,
            ])
            return CaptureOutcome(
                accepted: true,
                duplicate: false,
                message: "已记录 1 笔，待确认"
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
            await CaptureNotificationService.shared.postCapture(
                title: "银行短信已记录",
                body: "已记录 1 笔，待确认",
                txnId: nil
            )
            return CaptureOutcome(
                accepted: true,
                duplicate: false,
                message: "已记录 1 条银行短信，待确认"
            )
        } catch {
            return CaptureOutcome(
                accepted: false,
                duplicate: false,
                message: error.localizedDescription
            )
        }
    }

    private func rejectionMessage(_ reason: CaptureRejectReason?) -> String {
        switch reason {
        case .privacy: return "检测到密码或验证码，已丢弃"
        case .history: return "这是历史账单列表，不需要记录"
        case .noNumber: return "页面没有可识别金额或时间"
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
