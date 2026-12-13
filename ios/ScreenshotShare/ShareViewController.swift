import UIKit
import UniformTypeIdentifiers

/// 截屏预览页 Share sheet 里的入口。图片在扩展进程内完成 OCR 与页面过滤，
/// 只把识别后的待入账事件交给主 App；App 打开后不再读取原图做识别。
final class ShareViewController: UIViewController {
    private let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
    }

    override func beginRequest(with context: NSExtensionContext) {
        super.beginRequest(with: context)
        receiveFirstImage(from: context)
    }

    private func configureView() {
        view.backgroundColor = .systemBackground
        statusLabel.textAlignment = .center
        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.text = "正在本机识别…"
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(
                equalTo: view.layoutMarginsGuide.leadingAnchor
            ),
            statusLabel.trailingAnchor.constraint(
                equalTo: view.layoutMarginsGuide.trailingAnchor
            ),
            statusLabel.centerYAnchor.constraint(
                equalTo: view.centerYAnchor
            ),
        ])
    }

    private func receiveFirstImage(from context: NSExtensionContext) {
        let attachments: [NSItemProvider] = context.inputItems.compactMap {
            ($0 as? NSExtensionItem)?.attachments
        }.flatMap { $0 }
        let provider = attachments.first(where: { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        })
        CaptureLog.log(.info, "capture.ios_share_received", [
            "attachmentCount": attachments.count,
            "hasImage": provider != nil,
        ])
        guard let provider else {
            finish(success: false, message: "没有可记录的图片")
            return
        }

        provider.loadDataRepresentation(
            forTypeIdentifier: UTType.image.identifier
        ) { [weak self] data, error in
            DispatchQueue.main.async {
                CaptureLog.log(
                    data == nil ? .error : .debug,
                    "capture.ios_share_image_loaded",
                    [
                        "bytes": data?.count ?? 0,
                        "imageSha256": CaptureLog.imageHash(data),
                        "error": error?.localizedDescription ?? "",
                    ]
                )
                self?.prepareImage(data)
            }
        }
    }

    private func prepareImage(_ data: Data?) {
        guard let data else {
            finish(success: false, message: "截图无法读取")
            return
        }
        let capturedAt = Date()
        Task { [weak self] in
            let capture = await Task.detached(priority: .userInitiated) {
                SharedPageCaptureProcessor.prepare(
                    data,
                    at: capturedAt,
                    entry: "share"
                )
            }.value
            do {
                if capture.accepted {
                    _ = try PreparedCaptureQueue.enqueue(capture, at: capturedAt)
                }
                _ = await SharedCaptureNotification.postResult(
                    capture,
                    openPending: capture.accepted
                )
                await MainActor.run {
                    if capture.requiresConsent {
                        self?.finish(
                            success: false,
                            message: "请先打开寄己记同意隐私政策"
                        )
                    } else {
                        self?.finish(
                            success: capture.accepted,
                            message: capture.accepted
                                ? "识别完成\n已放入待入账"
                                : capture.message
                        )
                    }
                }
            } catch {
                CaptureLog.log(.error, "capture.ios_share_queue_failed", [
                    "bytes": data.count,
                    "imageSha256": CaptureLog.imageHash(data),
                    "error": error.localizedDescription,
                ])
                await MainActor.run {
                    self?.finish(
                        success: false,
                        message: "保存失败：\(error.localizedDescription)"
                    )
                }
            }
        }
    }

    private func finish(success: Bool, message: String) {
        loadViewIfNeeded()
        statusLabel.text = message
        statusLabel.textColor = success ? .label : .systemRed
        CaptureLog.log(
            success ? .info : .warning,
            "capture.ios_share_finished",
            ["success": success, "message": message]
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            if success {
                self?.extensionContext?.completeRequest(
                    returningItems: nil,
                    completionHandler: nil
                )
            } else {
                self?.extensionContext?.cancelRequest(
                    withError: NSError(
                        domain: "online.jjji.flowledger.share",
                        code: 1
                    )
                )
            }
        }
    }
}

