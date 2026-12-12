import Foundation

/// 截屏分享扩展与主 App 之间唯一的交接协议：
/// 扩展只把原始图片写入 App Group 的 inbox，主 App 回前台后再做隐私检查和 OCR。
enum SharedScreenshotQueue {
    static let appGroupID = "group.online.jjji.flowledger"
    private static let inboxName = "screenshots/inbox"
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
        pruneInbox()
        let inbox = try makeDirectory(named: inboxName)
        let milliseconds = Int64(date.timeIntervalSince1970 * 1_000)
        let name = String(format: "%013lld-%@.png", milliseconds, UUID().uuidString)
        let destination = inbox.appendingPathComponent(name)
        try data.write(to: destination, options: .atomic)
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
    static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private static func pruneInbox() {
        guard let files = try? pendingFiles(),
              files.count >= pendingLimit else {
            return
        }
        for file in files.prefix(files.count - pendingLimit + 1) {
            discard(file)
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
