import Foundation

/// 主 App 消费截屏 Share Extension 的原始图片队列。
/// 隐私检查、OCR、支付页过滤和队列落盘全部复用快捷指令的管线。
final class SharedScreenshotImporter {
    private let lock = NSLock()
    private var running = false
    private var rerun = false

    func importPendingIfNeeded() {
        lock.lock()
        if running {
            rerun = true
            lock.unlock()
            return
        }
        running = true
        lock.unlock()

        Task { [weak self] in
            await self?.importPending()
            self?.markFinished()
        }
    }

    private func importPending() async {
        guard let files = try? SharedScreenshotQueue.pendingFiles(),
              !files.isEmpty else {
            return
        }

        for file in files {
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch {
                SharedScreenshotQueue.discard(file)
                continue
            }

            let outcome = await PageCaptureService.shared.recordScreenshot(
                data,
                at: SharedScreenshotQueue.date(for: file)
            )

            if outcome.requiresConsent {
                // 用户同意隐私政策后再打开 App，仍有机会处理这张截图。
                return
            }
            // 不论识别成功、重复还是被业务规则拒绝，都不继续保留原始图。
            SharedScreenshotQueue.discard(file)
        }
    }

    private func markFinished() {
        lock.lock()
        running = false
        let shouldRerun = rerun
        rerun = false
        lock.unlock()
        if shouldRerun {
            importPendingIfNeeded()
        }
    }
}
