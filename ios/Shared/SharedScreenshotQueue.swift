import CryptoKit
import Foundation
import os

/// iOS 采集链路的本机 JSONL 日志。主 App、Share Extension 和快捷意图共用，
/// 写入 App Group 后随诊断包导出；图片只记录哈希，页面文字由识别阶段单独记录。
enum CaptureLog {
    private static let maxBytes = 256 * 1024
    private static let lock = NSLock()
    private static let logger = Logger(
        subsystem: "online.jjji.flowledger",
        category: "capture"
    )

    enum Level {
        case debug
        case info
        case warning
        case error

        var osLevel: OSLogType {
            switch self {
            case .debug: return .debug
            case .info: return .info
            case .warning: return .error
            case .error: return .fault
            }
        }

        var name: String {
            switch self {
            case .debug: return "debug"
            case .info: return "info"
            case .warning: return "warning"
            case .error: return "error"
            }
        }
    }

    static var sharedLogURL: URL? {
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedScreenshotQueue.appGroupID
        ) {
            return container
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("diagnostics", isDirectory: true)
                .appendingPathComponent("capture.log", isDirectory: false)
        }
        guard let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }
        return support
            .appendingPathComponent("diagnostics", isDirectory: true)
            .appendingPathComponent("capture.log", isDirectory: false)
    }

    static func log(
        _ level: Level,
        _ event: String,
        _ fields: [String: Any?] = [:]
    ) {
        let payload = compact(fields)
        logger.log(level: level.osLevel, "\(event, privacy: .public) \(payload, privacy: .public)")
        if ProcessInfo.processInfo.environment["FLOWLEDGER_CAPTURE_STDOUT"] == "1" {
            print("[flowledger-capture] \(event) \(payload)")
            print("[flowledger-capture-path] \(sharedLogURL?.path ?? "<nil>")")
        }
        write(level: level, event: event, fields: payload)
    }

    static func imageHash(_ data: Data?) -> String {
        guard let data else { return "" }
        return SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func compact(_ fields: [String: Any?]) -> [String: Any] {
        let compacted = fields.compactMapValues { $0 }
        guard JSONSerialization.isValidJSONObject(compacted) else {
            return compacted.mapValues { "\($0)" }
        }
        return compacted
    }

    private static func write(
        level: Level,
        event: String,
        fields: [String: Any]
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard let url = sharedLogURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let record: [String: Any] = [
                "at": ISO8601DateFormatter().string(from: Date()),
                "level": level.name,
                "event": event,
                "fields": fields,
            ]
            let line = try JSONSerialization.data(
                withJSONObject: record,
                options: [.sortedKeys]
            )
            if FileManager.default.fileExists(atPath: url.path) {
                let attributes = try FileManager.default.attributesOfItem(
                    atPath: url.path
                )
                if let size = attributes[.size] as? Int, size > maxBytes {
                    try trim(url)
                }
            }
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.write(contentsOf: Data("\n".utf8))
        } catch {
            logger.error("capture log write failed: \(error, privacy: .public)")
            if ProcessInfo.processInfo.environment["FLOWLEDGER_CAPTURE_STDOUT"] == "1" {
                print("[flowledger-capture-write-error] \(error)")
            }
        }
    }

    private static func trim(_ url: URL) throws {
        let bytes = try Data(contentsOf: url)
        var start = max(0, bytes.count - maxBytes)
        while start < bytes.count, bytes[start] != 0x0A {
            start += 1
        }
        if start < bytes.count { start += 1 }
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent("capture.log.tmp")
        try bytes.subdata(in: start..<bytes.count).write(to: temporary, options: .atomic)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        try? FileManager.default.removeItem(at: temporary)
    }
}

/// 截屏分享扩展与主 App 之间唯一的交接协议：
/// 扩展只把原始图片写入 App Group 的 inbox，主 App 回前台后再做隐私检查和 OCR。
enum SharedScreenshotQueue {
    static let appGroupID = "group.online.jjji.flowledger"
    /// 放在 App Group 的 `Library` 下，devicectl 也能直接读取，便于真机排查。
    private static let inboxName = "Library/screenshots/inbox"
    private static let pendingLimit = 20
    private static let supportedExtensions = [
        "png", "jpg", "jpeg", "heic", "heif", "data",
    ]

    enum QueueError: LocalizedError {
        case containerUnavailable

        var errorDescription: String? {
            switch self {
            case .containerUnavailable:
                return "App Group 不可用，无法保存分享的截图"
            }
        }
    }

    static func enqueue(_ data: Data, at date: Date = Date()) throws {
        CaptureLog.log(
            .info,
            "capture.ios_share_queue_started",
            ["bytes": data.count, "capturedAt": ISO8601DateFormatter().string(from: date)]
        )
        pruneInbox()
        let inbox = try makeDirectory(named: inboxName)
        let milliseconds = Int64(date.timeIntervalSince1970 * 1_000)
        let name = String(format: "%013lld-%@.png", milliseconds, UUID().uuidString)
        let destination = inbox.appendingPathComponent(name)
        try data.write(to: destination, options: .atomic)
        CaptureLog.log(.info, "capture.ios_share_queue_enqueued", [
            "bytes": data.count,
            "file": name,
            "inbox": inbox.path,
        ])
    }

    static func pendingFiles() throws -> [URL] {
        let inbox = try makeDirectory(named: inboxName)
        let files = try FileManager.default.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )
        return files
            .filter { file in
                supportedExtensions.contains(
                    file.pathExtension.lowercased()
                )
            }
            .sorted { lhs, rhs in
                date(for: lhs) < date(for: rhs)
            }
    }

    static func date(for url: URL) -> Date {
        let name = url.lastPathComponent
        let prefix = name.split(separator: "-", maxSplits: 1).first
        if let milliseconds = prefix.flatMap({ Int64($0) }) {
            return Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000)
        }
        let values = try? url.resourceValues(
            forKeys: [.contentModificationDateKey]
        )
        return values?.contentModificationDate ?? Date()
    }

    /// 识别完成或确认不是支付页后立即删除原始截图，避免长期留存在 App Group。
    static func discard(_ url: URL, reason: String) {
        try? FileManager.default.removeItem(at: url)
        CaptureLog.log(.info, "capture.ios_share_queue_discarded", [
            "file": url.lastPathComponent,
            "reason": reason,
        ])
    }

    private static func pruneInbox() {
        guard let files = try? pendingFiles(),
              files.count >= pendingLimit else {
            return
        }
        for file in files.prefix(files.count - pendingLimit + 1) {
            discard(file, reason: "inbox_limit")
        }
    }

    private static func makeDirectory(named relativePath: String) throws -> URL {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) else {
            throw QueueError.containerUnavailable
        }
        let directory = container.appendingPathComponent(
            relativePath,
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }
}
