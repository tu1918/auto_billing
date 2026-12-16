import Foundation

final class CaptureEventStore {
    /// 只压掉「手滑连点 / 连分享」这类秒级重复。更长时间的同图重送必须
    /// 交给 Dart：用户删掉流水后重新截图，要按「删除后不再识别」偏好重放。
    private static let duplicateWindow: TimeInterval = 60
    private let root: URL
    private let lock = NSRecursiveLock()

    init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first!
            self.root = support.appendingPathComponent("capture", isDirectory: true)
        }
    }

    @discardableResult
    func enqueue(
        captureSource: String,
        payload: String,
        occurredAt: Date,
        meta: [String: String]
    ) throws -> URL? {
        lock.lock()
        defer { lock.unlock() }

        let queue = queueName(for: captureSource)
        let occurredAtMs = Int64(occurredAt.timeIntervalSince1970 * 1_000)
        if isDuplicate(
            queue: queue,
            imageHash: meta["imageSha256"],
            occurredAtMs: occurredAtMs
        ) {
            return nil
        }

        let pending = root
            .appendingPathComponent(queue, isDirectory: true)
            .appendingPathComponent("pending", isDirectory: true)
        try FileManager.default.createDirectory(
            at: pending,
            withIntermediateDirectories: true
        )

        let id = UUID().uuidString
        let name = String(format: "%013lld-%@.json", occurredAtMs, id)
        let url = pending.appendingPathComponent(name)
        let event: [String: Any] = [
            "id": id,
            "source": captureSource,
            "payload": payload,
            "occurredAtMs": occurredAtMs,
            "meta": meta,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: event,
            options: [.sortedKeys]
        )
        try data.write(to: url, options: .atomic)
        CaptureLog.log(.info, "capture.ios_store_enqueued", [
            "eventFile": url.path,
            "queue": queue,
            "eventId": id,
        ])
        CaptureSignalCenter.shared.notify(queue: queue)
        return url
    }

    /// 应用活动写 App Group：主 App、快捷指令和分享扩展读同一份记录。
    func appendActivity(
        app: String,
        event: String,
        at: Date = Date()
    ) throws {
        SharedActivityHint.record(app: app, event: event, at: at)
    }

    /// 分享扩展与快捷指令是两条入口，靠图片 SHA-256 在同一个 page 队列里
    /// 合并；不要求 pageKind：iOS 截图没有系统页面类型，旧逻辑因此从未命中。
    private func isDuplicate(
        queue: String,
        imageHash: String?,
        occurredAtMs: Int64
    ) -> Bool {
        guard let imageHash, !imageHash.isEmpty else { return false }
        let queueRoot = root.appendingPathComponent(queue, isDirectory: true)
        for folder in ["pending", "processed"] {
            let directory = queueRoot.appendingPathComponent(folder, isDirectory: true)
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ) else {
                continue
            }
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file),
                      let raw = try? JSONSerialization.jsonObject(with: data),
                      let event = raw as? [String: Any],
                      let existingMs = event["occurredAtMs"] as? NSNumber,
                      abs(Int64(truncating: existingMs) - occurredAtMs)
                        <= Int64(Self.duplicateWindow * 1_000),
                      let existingMeta = event["meta"] as? [String: Any],
                      existingMeta["imageSha256"] as? String == imageHash else {
                    continue
                }
                return true
            }
        }
        return false
    }

    private func queueName(for captureSource: String) -> String {
        captureSource == "bankSms" ? "sms" : "page"
    }
}

final class CaptureSignalCenter {
    static let shared = CaptureSignalCenter()
    private var handler: ((String) -> Void)?
    private var bufferedQueues: [String] = []
    private let lock = NSLock()

    func setHandler(_ handler: ((String) -> Void)?) {
        lock.lock()
        self.handler = handler
        CaptureLog.log(
            handler == nil ? .info : .debug,
            handler == nil
                ? "capture.ios_signal_listener_detached"
                : "capture.ios_signal_listener_attached"
        )
        let pending = bufferedQueues
        bufferedQueues.removeAll()
        lock.unlock()

        // Flutter 事件通道晚于启动/回前台导入时，这里重放已发生的信号。
        if let handler {
            for queue in pending {
                CaptureLog.log(.info, "capture.ios_signal_replayed", ["queue": queue])
                handler(queue)
            }
        }
    }

    func notify(queue: String) {
        lock.lock()
        let handler = self.handler
        var buffered = false
        if handler == nil && !bufferedQueues.contains(queue) {
            bufferedQueues.append(queue)
            buffered = true
        }
        lock.unlock()
        CaptureLog.log(
            buffered ? .warning : .info,
            buffered ? "capture.ios_signal_buffered" : "capture.ios_signal_delivered",
            ["queue": queue]
        )
        handler?(queue)
    }
}
