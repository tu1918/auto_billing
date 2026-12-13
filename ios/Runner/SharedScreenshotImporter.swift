import Foundation

/// 主 App 优先消费 Share Extension 已识别好的文字事件；旧版本留下的原始图片
/// 仍走原来的 OCR 管线，保证升级期间的分享不会丢。
final class SharedScreenshotImporter {
    private let lock = NSLock()
    private var running = false
    private var rerun = false

    func importPendingIfNeeded() {
        lock.lock()
        if running {
            rerun = true
            lock.unlock()
            CaptureLog.log(.debug, "capture.ios_import_rerun_requested")
            return
        }
        running = true
        lock.unlock()
        CaptureLog.log(.info, "capture.ios_import_requested")

        Task { [weak self] in
            await self?.importPending()
            self?.markFinished()
        }
    }

    private func importPending() async {
        await importPreparedCaptures()
        let files = (try? SharedScreenshotQueue.pendingFiles()) ?? []
        CaptureLog.log(.info, "capture.ios_import_started", [
            "pendingCount": files.count,
        ])
        guard !files.isEmpty else { return }

        for file in files {
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch {
                CaptureLog.log(.error, "capture.ios_import_read_failed", [
                    "file": file.lastPathComponent,
                    "error": error.localizedDescription,
                ])
                SharedScreenshotQueue.discard(file, reason: "read_failed")
                continue
            }

            let outcome = await PageCaptureService.shared.recordScreenshot(
                data,
                at: SharedScreenshotQueue.date(for: file),
                entry: "share"
            )
            CaptureLog.log(.info, "capture.ios_import_outcome", [
                "file": file.lastPathComponent,
                "bytes": data.count,
                "imageSha256": CaptureLog.imageHash(data),
                "accepted": outcome.accepted,
                "duplicate": outcome.duplicate,
                "requiresConsent": outcome.requiresConsent,
                "message": outcome.message,
            ])

            if outcome.requiresConsent {
                // 用户同意隐私政策后再打开 App，仍有机会处理这张截图。
                CaptureLog.log(.warning, "capture.ios_import_paused_for_consent", [
                    "file": file.lastPathComponent,
                ])
                return
            }
            // 不论识别成功、重复还是被业务规则拒绝，都不继续保留原始图。
            SharedScreenshotQueue.discard(file, reason: "processed")
        }
        CaptureLog.log(.info, "capture.ios_import_finished")
    }

    private func importPreparedCaptures() async {
        let files = (try? PreparedCaptureQueue.pendingFiles()) ?? []
        guard !files.isEmpty else { return }
        CaptureLog.log(.info, "capture.ios_prepared_import_started", [
            "pendingCount": files.count,
        ])
        for file in files {
            do {
                let prepared = try PreparedCaptureFile.load(file)
                let queued = try CaptureEventStore().enqueue(
                    captureSource: "page",
                    payload: prepared.payload,
                    occurredAt: prepared.occurredAt,
                    meta: prepared.meta
                )
                CaptureLog.log(.info, "capture.ios_prepared_imported", [
                    "file": file.lastPathComponent,
                    "duplicate": queued == nil,
                    "occurredAt": prepared.occurredAt
                        .ISO8601Format(),
                ])
                PreparedCaptureQueue.discard(file, reason: "imported")
            } catch {
                CaptureLog.log(.error, "capture.ios_prepared_import_failed", [
                    "file": file.lastPathComponent,
                    "error": error.localizedDescription,
                ])
                PreparedCaptureQueue.discard(file, reason: "invalid")
            }
        }
        CaptureLog.log(.info, "capture.ios_prepared_import_finished")
    }

    private func markFinished() {
        lock.lock()
        running = false
        let shouldRerun = rerun
        rerun = false
        lock.unlock()
        CaptureLog.log(.debug, "capture.ios_import_worker_finished", ["rerun": shouldRerun])
        if shouldRerun {
            importPendingIfNeeded()
        }
    }
}
