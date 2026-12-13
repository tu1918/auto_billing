import Foundation

final class CaptureEventStore {
    private static let duplicateWindow: TimeInterval = 10 * 60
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
            pageKind: meta["pageKind"],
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

    func appendActivity(
        app: String,
        event: String,
        at: Date = Date()
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let record: [String: Any] = [
            "app": app,
            "event": event,
            "at": ISO8601DateFormatter().string(from: at),
        ]
        let data = try JSONSerialization.data(withJSONObject: record)
        let url = root.appendingPathComponent("activity.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.write(contentsOf: Data("\n".utf8))
    }

    private func isDuplicate(
        queue: String,
        imageHash: String?,
        pageKind: String?,
        occurredAtMs: Int64
    ) -> Bool {
        guard let imageHash, !imageHash.isEmpty,
              let pageKind, !pageKind.isEmpty else {
            return false
        }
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
                      existingMeta["imageSha256"] as? String == imageHash,
                      existingMeta["pageKind"] as? String == pageKind else {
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
