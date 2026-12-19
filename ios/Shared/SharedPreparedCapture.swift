import Foundation
import UserNotifications

struct PreparedPageCapture {
    let accepted: Bool
    let requiresConsent: Bool
    let message: String
    let payload: String
    let sourceKey: String
    let captureSource: String
    let hintConfidence: String
    let traceId: String
    let imageHash: String
}

/// 分享扩展不能读取主 App 沙盒。同意状态由 Dart 侧在每次变更后镜像到
/// App Group；扩展只认这份镜像，撤回同意后不会继续处理分享的截图。
enum SharedCaptureConsent {
    private static let appGroupID = SharedScreenshotQueue.appGroupID
    private static let fileName = "privacy_consent.json"

    static func pageCaptureAllowed() -> Bool {
        guard let json = load() else { return false }
        let policy = json["policyVersion"] as? String ?? ""
        return json["granted"] as? Bool == true && !policy.isEmpty
    }

    static func autoOpenCaptureReviewAllowed() -> Bool {
        guard pageCaptureAllowed(), let json = load() else { return false }
        return json["autoOpenCaptureReview"] as? Bool == true
    }

    /// 未识别到流水 / 截图未识别 的通知开关；旧镜像没有这个键时默认开启，
    /// 与 Dart 侧新增通知类型的默认值保持一致。
    static func captureMissedNotificationAllowed() -> Bool {
        guard pageCaptureAllowed(), let json = load() else { return false }
        return json["captureMissedNotify"] as? Bool ?? true
    }

    static func mirror(_ json: [String: Any]) {
        do {
            let directory = consentURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(
                withJSONObject: json,
                options: [.sortedKeys]
            )
            try data.write(to: consentURL, options: .atomic)
        } catch {
            CaptureLog.log(.error, "capture.ios_consent_mirror_failed", [
                "error": error.localizedDescription,
            ])
        }
    }

    static func mirrorFromAppContainer() {
        guard let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return
        }
        let source = support.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: source),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let json = raw as? [String: Any] else {
            return
        }
        mirror(json)
    }

    private static func load() -> [String: Any]? {
        guard let data = try? Data(contentsOf: consentURL),
              let raw = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        return raw as? [String: Any]
    }

    private static var consentURL: URL {
        let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("capture-state", isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }
}

/// 分享扩展与主 App 之间的“打开待入账”一次性请求。请求里不带金额、
/// 商户或账户；真实流水仍通过 PreparedCaptureQueue 交接。
enum SharedCaptureReviewHandoff {
    static let openURL = URL(string: "flowledger://capture/review")!
    private static let fileName = "capture_review_request.json"

    /// 「识别后自动打开应用」开关打开时，不再看这次识别结果，一律拉起宿主 App：
    /// 识别到待入账就走交接卡片，没有结果由 App 前台弹窗说明原因。
    static func opensAutomatically(userEnabled: Bool) -> Bool {
        userEnabled
    }

    static func request(openAutomatically: Bool, at: Date = Date()) {
        guard let url = requestURL else { return }
        let payload: [String: Any] = [
            "requestedAtMs": Int64(at.timeIntervalSince1970 * 1_000),
            "openOnNextAppActive": openAutomatically,
        ]
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(
                withJSONObject: payload,
                options: [.sortedKeys]
            )
            try data.write(to: url, options: .atomic)
            CaptureLog.log(.info, "capture.ios_review_request_queued", [
                "openAutomatically": openAutomatically,
            ])
        } catch {
            CaptureLog.log(.error, "capture.ios_review_request_failed", [
                "error": error.localizedDescription,
            ])
        }
    }

    /// 识别最终被拒时撤销这次自动跳转，避免下一次打开 App 误开空卡片。
    static func cancel() {
        guard let url = requestURL else { return }
        try? FileManager.default.removeItem(at: url)
        CaptureLog.log(.info, "capture.ios_review_request_cancelled")
    }

    /// 用户在分享扩展里主动点“查看待入账”时，把下一次前台请求升级为
    /// 立即打开卡片；无开关时仅打开 App 不触发自动跳转。
    static func markUserRequested() {
        guard let url = requestURL,
              let data = try? Data(contentsOf: url),
              var json = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any] else {
            request(openAutomatically: true)
            return
        }
        json["openOnNextAppActive"] = true
        do {
            let updated = try JSONSerialization.data(
                withJSONObject: json,
                options: [.sortedKeys]
            )
            try updated.write(to: url, options: .atomic)
        } catch {
            CaptureLog.log(.error, "capture.ios_review_request_update_failed", [
                "error": error.localizedDescription,
            ])
        }
    }

    static func consume() -> Bool {
        guard let url = requestURL,
              FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        let data = try? Data(contentsOf: url)
        let json = data.flatMap {
            try? JSONSerialization.jsonObject(with: $0)
        } as? [String: Any]
        try? FileManager.default.removeItem(at: url)
        let shouldOpen = json?["openOnNextAppActive"] as? Bool == true
        CaptureLog.log(.info, "capture.ios_review_request_consumed", [
            "shouldOpen": shouldOpen,
        ])
        return shouldOpen
    }

    private static var requestURL: URL? {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier:
                SharedScreenshotQueue.appGroupID
        ) else {
            return nil
        }
        return root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("capture-state", isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }
}

/// 识别完成却没有产出待入账（被拒 / 重复）时留给 App 的一次性说明。
/// 快捷指令与分享扩展在开关打开时都会直接拉起 App，原因由 App 前台弹窗负责。
enum SharedCaptureOutcomeNotice {
    private static let fileName = "capture_outcome_notice.json"

    static func record(title: String, message: String, at: Date = Date()) {
        guard let url = noticeURL else { return }
        let payload: [String: Any] = [
            "title": title,
            "message": message,
            "atMs": Int64(at.timeIntervalSince1970 * 1_000),
        ]
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(
                withJSONObject: payload,
                options: [.sortedKeys]
            )
            try data.write(to: url, options: .atomic)
            CaptureLog.log(.info, "capture.ios_outcome_notice_queued", [
                "title": title,
            ])
        } catch {
            CaptureLog.log(.error, "capture.ios_outcome_notice_failed", [
                "error": error.localizedDescription,
            ])
        }
    }

    /// 读出并清掉待展示的说明；没有记录时返回 nil。
    static func consume() -> [String: Any]? {
        guard let url = noticeURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let json = raw as? [String: Any],
              let message = json["message"] as? String,
              !message.isEmpty else {
            return nil
        }
        let title = json["title"] as? String ?? ""
        let atMs = (json["atMs"] as? NSNumber)?.int64Value ?? 0
        CaptureLog.log(.info, "capture.ios_outcome_notice_consumed", [
            "title": title,
        ])
        return ["title": title, "message": message, "atMs": atMs]
    }

    private static var noticeURL: URL? {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier:
                SharedScreenshotQueue.appGroupID
        ) else {
            return nil
        }
        return root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("capture-state", isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }
}

/// 「记录应用活动」快捷指令把 App 打开/关闭时间写进 App Group：截图进来时
/// 主 App 与分享扩展读同一份记录，把来源线索交给 Dart 的来源判断流程。
enum SharedActivityHint {
    private static let maxBytes = 64 * 1024
    /// 只认截图时刻附近的活动记录，超出窗口不猜来源。
    static let window: TimeInterval = 120

    static func record(app: String, event: String, at: Date = Date()) {
        let name = app.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let url = try logURL()
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let isOpen = event.lowercased().hasPrefix("open") || event == "打开"
            let record: [String: Any] = [
                "app": name,
                "event": isOpen ? "open" : "close",
                "at": ISO8601DateFormatter().string(from: at),
            ]
            let line = try JSONSerialization.data(
                withJSONObject: record,
                options: [.sortedKeys]
            )
            trimIfNeeded(url)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.write(contentsOf: Data("\n".utf8))
            CaptureLog.log(.debug, "capture.ios_activity_recorded", [
                "app": name,
                "event": isOpen ? "open" : "close",
            ])
        } catch {
            CaptureLog.log(.warning, "capture.ios_activity_write_failed", [
                "error": error.localizedDescription,
            ])
        }
    }

    /// 返回截图时刻前后最近一次「打开」的 App。最近一次是「关闭」或超出
    /// 窗口时返回 nil，交给来源提示与截图文字判断。
    static func recentApp(
        before date: Date = Date(),
        window: TimeInterval = window
    ) -> String? {
        guard let url = try? logURL(),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var latest: (app: String, open: Bool, at: Date)?
        for line in text.split(separator: "\n").reversed() {
            guard let lineData = line.data(using: .utf8),
                  let raw = try? JSONSerialization.jsonObject(with: lineData),
                  let json = raw as? [String: Any],
                  let app = json["app"] as? String,
                  let event = json["event"] as? String,
                  let atText = json["at"] as? String,
                  let at = fractional.date(from: atText)
                    ?? formatter.date(from: atText) else {
                continue
            }
            if at > date.addingTimeInterval(5) { continue }
            latest = (app, event == "open", at)
            break
        }
        guard let latest, date.timeIntervalSince(latest.at) <= window else {
            return nil
        }
        return latest.open ? latest.app : nil
    }

    private static func logURL() throws -> URL {
        if let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier:
                SharedScreenshotQueue.appGroupID
        ) {
            return root
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("capture-state", isDirectory: true)
                .appendingPathComponent("activity.jsonl", isDirectory: false)
        }
        // 单元测试或不支持 App Group 的环境退到本进程沙盒，采集仍能继续。
        guard let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw SharedScreenshotQueue.QueueError.containerUnavailable
        }
        return support
            .appendingPathComponent("capture-state", isDirectory: true)
            .appendingPathComponent("activity.jsonl", isDirectory: false)
    }

    private static func trimIfNeeded(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(
                atPath: url.path
            ),
            let size = attributes[.size] as? Int, size > maxBytes,
            let data = try? Data(contentsOf: url) else {
            return
        }
        var start = max(0, data.count - maxBytes)
        while start < data.count, data[start] != 0x0A { start += 1 }
        if start < data.count { start += 1 }
        try? data.subdata(in: start..<data.count)
            .write(to: url, options: .atomic)
    }
}

enum SharedPageCaptureProcessor {
    private static let recognizer = VisionTextRecognizer()

    static func prepare(
        _ data: Data,
        at: Date = Date(),
        hint: String? = nil,
        entry: String
    ) -> PreparedPageCapture {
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
        guard SharedCaptureConsent.pageCaptureAllowed() else {
            CaptureLog.log(.warning, "capture.ios_consent_rejected", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
            ])
            return rejected(
                CaptureError.consentRequired,
                traceId: traceId,
                imageHash: imageHash,
                requiresConsent: true
            )
        }
        guard let rules = PageWordRules.loadFromBundle() else {
            CaptureLog.log(.error, "capture.ios_rules_unavailable", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
            ])
            return rejected(
                CaptureError.rulesUnavailable,
                traceId: traceId,
                imageHash: imageHash
            )
        }

        CaptureLog.log(.debug, "capture.ios_rules_loaded", [
            "entry": entry,
            "traceId": traceId,
            "rulesVersion": rules.version,
        ])
        do {
            let startedAt = Date()
            let lines = try recognizer.recognize(imageData: data)
            CaptureLog.log(.info, "capture.ios_ocr_finished", [
                "entry": entry,
                "traceId": traceId,
                "durationMs": Int(Date().timeIntervalSince(startedAt) * 1_000),
                "lineCount": lines.count,
                "imageSha256": imageHash,
                "payload": lines.joined(separator: "\n"),
            ])
            // 用户主动提交的截图只在本机识别，不因出现「密码 / 验证码」整条丢弃；
            // 是否可入账交给 Dart 解析判断。
            let decision = PageIngressGuard.inspect(
                lines: lines,
                rules: rules,
                enforcePrivacyWords: false
            )
            // 分享扩展需要在这里决定是否把宿主 App 拉到前台。先确认截图里
            // 有唯一、正向的实付金额；没有就不启动 App，也不把无证据的图片
            // 当作成功采集。最终金额、订单号与去重仍由 Dart 解析器决定。
            let evidence = PaidAmountEvidence.inspect(lines: lines)
            let accepted = decision.allowed && evidence.recognized
            let message = decision.allowed
                ? evidence.message
                : rejectionMessage(decision.reason)
            CaptureLog.log(
                accepted ? .info : .warning,
                "capture.ios_filter_finished",
                [
                    "entry": entry,
                    "traceId": traceId,
                    "accepted": accepted,
                    "technicalAccepted": decision.allowed,
                    "paidAmountRecognized": evidence.recognized,
                    "reason": decision.reason.map(String.init(describing:)) ?? "",
                    "message": message,
                    "payload": decision.payload,
                    "imageSha256": imageHash,
                ]
            )
            return PreparedPageCapture(
                accepted: accepted,
                requiresConsent: false,
                message: message,
                payload: decision.payload,
                sourceKey: "ios.manual",
                captureSource: "page",
                hintConfidence: hint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? "high" : "low",
                traceId: traceId,
                imageHash: imageHash
            )
        } catch {
            CaptureLog.log(.error, "capture.ios_recognize_failed", [
                "entry": entry,
                "traceId": traceId,
                "imageSha256": imageHash,
                "error": error.localizedDescription,
            ])
            return rejected(
                error,
                traceId: traceId,
                imageHash: imageHash
            )
        }
    }

    private static func rejected(
        _ error: Error,
        traceId: String,
        imageHash: String,
        requiresConsent: Bool = false
    ) -> PreparedPageCapture {
        PreparedPageCapture(
            accepted: false,
            requiresConsent: requiresConsent,
            message: error.localizedDescription,
            payload: "",
            sourceKey: "ios.manual",
            captureSource: "page",
            hintConfidence: "low",
            traceId: traceId,
            imageHash: imageHash
        )
    }

    private static func rejectionMessage(_ reason: PageIngressReason?) -> String {
        switch reason {
        case .privacy: return "检测到密码或验证码，已丢弃"
        case .tooLarge: return "页面文字过多，已忽略"
        case .empty: return "截图里没有可识别文字"
        case nil: return "未识别支付页"
        }
    }
}

struct PreparedCaptureFile {
    let payload: String
    let occurredAt: Date
    let meta: [String: String]

    static func load(_ url: URL) throws -> PreparedCaptureFile {
        let data = try Data(contentsOf: url)
        guard let raw = try JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let payload = raw["payload"] as? String,
              !payload.isEmpty,
              let occurredAtMs = raw["occurredAtMs"] as? NSNumber else {
            throw CaptureError.invalidImage
        }
        let meta = (raw["meta"] as? [String: Any])?.mapValues { "\($0)" } ?? [:]
        return PreparedCaptureFile(
            payload: payload,
            occurredAt: Date(
                timeIntervalSince1970: occurredAtMs.doubleValue / 1_000
            ),
            meta: meta
        )
    }
}

enum PreparedCaptureQueue {
    static func enqueue(_ capture: PreparedPageCapture, at: Date) throws -> URL? {
        guard capture.accepted, !capture.payload.isEmpty else { return nil }
        let directory = try pendingDirectory()
        let milliseconds = Int64(at.timeIntervalSince1970 * 1_000)
        let id = UUID().uuidString
        let url = directory.appendingPathComponent(
            String(format: "%013lld-%@.json", milliseconds, id)
        )
        let event: [String: Any] = [
            "id": id,
            "source": capture.captureSource,
            "payload": capture.payload,
            "occurredAtMs": milliseconds,
            "meta": [
                "package": capture.sourceKey,
                "sourceHint": "",
                // 分享扩展与快捷指令共用同一份应用活动记录，截图来自哪个
                // App 由 Dart 的来源判断流程决定，这里只交原始线索。
                "activityHint": SharedActivityHint.recentApp(before: at) ?? "",
                "entry": "share",
                "manual": "true",
                "hintConfidence": capture.hintConfidence,
                "capturedAt": ISO8601DateFormatter().string(from: at),
                "imageSha256": capture.imageHash,
                "traceId": capture.traceId,
                "enrichment": "false",
                "truncated": "false",
                "prepared": "true",
            ],
        ]
        let data = try JSONSerialization.data(
            withJSONObject: event,
            options: [.sortedKeys]
        )
        try data.write(to: url, options: .atomic)
        CaptureLog.log(.info, "capture.ios_prepared_enqueued", [
            "eventFile": url.path,
            "eventId": id,
            "imageSha256": capture.imageHash,
        ])
        return url
    }

    static func pendingFiles() throws -> [URL] {
        let directory = try pendingDirectory()
        return try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func discard(_ url: URL, reason: String) {
        try? FileManager.default.removeItem(at: url)
        CaptureLog.log(.info, "capture.ios_prepared_discarded", [
            "file": url.lastPathComponent,
            "reason": reason,
        ])
    }

    private static func pendingDirectory() throws -> URL {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier:
                SharedScreenshotQueue.appGroupID
        ) else {
            throw SharedScreenshotQueue.QueueError.containerUnavailable
        }
        let directory = root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("captures", isDirectory: true)
            .appendingPathComponent("pending", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }
}

struct SharedBillFilePayload {
    let id: String
    let fileName: String
    let receivedAt: Date
    let bytes: Data
}

/// 系统分享进来的原始账单。扩展写 App Group，主 App 取走后回执删除；
/// 解析与去重仍由 Dart 的账单收件箱完成。
enum SharedBillQueue {
    static let maxBytes = 32 * 1024 * 1024
    private static let pendingLimit = 20
    private static let supportedExtensions = [
        "zip", "csv", "xlsx", "pdf",
    ]

    enum QueueError: LocalizedError {
        case unsupportedFile
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .unsupportedFile:
                return "只支持 CSV、XLSX、ZIP 或 PDF 账单"
            case .tooLarge:
                return "账单文件超过 32MB"
            }
        }
    }

    static func enqueue(
        _ data: Data,
        fileName originalName: String,
        at date: Date = Date()
    ) throws -> String {
        let fileName = URL(
            fileURLWithPath: originalName
        ).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        guard !fileName.isEmpty, supportedExtensions.contains(ext) else {
            throw QueueError.unsupportedFile
        }
        guard data.count <= maxBytes else {
            throw QueueError.tooLarge
        }

        pruneIfNeeded()
        let directory = try pendingDirectory()
        let id = UUID().uuidString
        let payloadURL = directory.appendingPathComponent("\(id).bin")
        let metaURL = directory.appendingPathComponent("\(id).json")
        let meta: [String: Any] = [
            "id": id,
            "fileName": fileName,
            "receivedAtMs": Int64(date.timeIntervalSince1970 * 1_000),
        ]
        do {
            try data.write(to: payloadURL, options: .atomic)
            let metaData = try JSONSerialization.data(
                withJSONObject: meta,
                options: [.sortedKeys]
            )
            try metaData.write(to: metaURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: payloadURL)
            try? FileManager.default.removeItem(at: metaURL)
            throw error
        }
        CaptureLog.log(.info, "capture.ios_bill_enqueued", [
            "file": fileName,
            "bytes": data.count,
            "fileId": id,
        ])
        return id
    }

    static func pending() throws -> [SharedBillFilePayload] {
        let directory = try pendingDirectory()
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "json" }

        var result: [SharedBillFilePayload] = []
        for metaURL in files {
            guard let metaData = try? Data(contentsOf: metaURL),
                  let raw = try? JSONSerialization.jsonObject(with: metaData),
                  let meta = raw as? [String: Any],
                  let id = meta["id"] as? String,
                  let fileName = meta["fileName"] as? String,
                  let receivedAtMs = meta["receivedAtMs"] as? NSNumber,
                  isSafeID(id) else {
                continue
            }
            let payloadURL = directory.appendingPathComponent("\(id).bin")
            guard let data = try? Data(contentsOf: payloadURL),
                  !data.isEmpty else {
                continue
            }
            result.append(
                SharedBillFilePayload(
                    id: id,
                    fileName: fileName,
                    receivedAt: Date(
                        timeIntervalSince1970:
                            receivedAtMs.doubleValue / 1_000
                    ),
                    bytes: data
                )
            )
        }
        return result.sorted { $0.receivedAt < $1.receivedAt }
    }

    static func discard(_ ids: [String]) {
        guard let directory = try? pendingDirectory() else { return }
        for id in ids where isSafeID(id) {
            try? FileManager.default.removeItem(
                at: directory.appendingPathComponent("\(id).bin")
            )
            try? FileManager.default.removeItem(
                at: directory.appendingPathComponent("\(id).json")
            )
            CaptureLog.log(.info, "capture.ios_bill_discarded", ["fileId": id])
        }
    }

    private static func pruneIfNeeded() {
        guard let directory = try? pendingDirectory(),
              let payloads = try? pending(),
              payloads.count >= pendingLimit else {
            return
        }
        discard(
            payloads
                .prefix(payloads.count - pendingLimit + 1)
                .map(\.id)
        )
    }

    private static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty
            && !id.contains("/")
            && !id.contains("\\")
            && id != "."
            && id != ".."
    }

    private static func pendingDirectory() throws -> URL {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier:
                SharedScreenshotQueue.appGroupID
        ) else {
            throw SharedScreenshotQueue.QueueError.containerUnavailable
        }
        let directory = root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("bills", isDirectory: true)
            .appendingPathComponent("pending", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }
}

enum SharedCaptureNotification {
    static func postResult(
        _ capture: PreparedPageCapture,
        openPending: Bool
    ) async -> Bool {
        // 预筛阶段就被拒的截图和「已收到但没识别出待入账」是两种结果：
        // 前者在扩展里直接说明原因，后者由主 App 识别完再发另一条通知。
        if !capture.accepted && !SharedCaptureConsent.captureMissedNotificationAllowed() {
            CaptureLog.log(.info, "capture.ios_result_notify_disabled", [
                "captureAccepted": false,
            ])
            return false
        }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else {
            CaptureLog.log(.warning, "capture.ios_result_notify_unavailable", [
                "captureAccepted": capture.accepted,
            ])
            return false
        }
        let content = UNMutableNotificationContent()
        content.title = capture.accepted ? "截图已收到" : "截图未识别"
        content.body = capture.message
        content.sound = .default
        content.threadIdentifier = "flowledger-capture-result"
        if openPending {
            content.userInfo = ["captureAction": "pending"]
        }
        let request = UNNotificationRequest(
            identifier: "flowledger-capture-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            CaptureLog.log(.info, "capture.ios_result_notify_posted", [
                "captureAccepted": capture.accepted,
                "openPending": openPending,
            ])
            return true
        } catch {
            CaptureLog.log(.warning, "capture.ios_result_notify_failed", [
                "captureAccepted": capture.accepted,
                "error": error.localizedDescription,
            ])
            return false
        }
    }

    static func postBillResult(fileCount: Int, failed: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = failed ? "账单保存失败" : "账单已收到"
        content.body = failed
            ? "请重新分享账单文件"
            : (fileCount == 1
                ? "打开寄己记后会自动导入"
                : "共 \(fileCount) 份，打开寄己记后会自动导入")
        content.sound = .default
        content.threadIdentifier = "flowledger-bill-import"
        if !failed {
            content.userInfo = ["billAction": "import"]
        }
        try? await center.add(
            UNNotificationRequest(
                identifier: "flowledger-bill-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
        )
    }
}
