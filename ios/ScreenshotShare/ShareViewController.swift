import UIKit
import UniformTypeIdentifiers

/// 截屏预览页 Share sheet 里的入口。只接收图片并交给 App Group 队列，
/// OCR 与业务过滤仍由主 App 在前台按用户隐私设置执行。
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
        statusLabel.text = "正在交给寄己记…"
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
                self?.queueImage(data)
            }
        }
    }

    private func queueImage(_ data: Data?) {
        guard let data else {
            finish(success: false, message: "截图无法读取")
            return
        }
        do {
            try SharedScreenshotQueue.enqueue(data)
            finish(success: true, message: "已交给寄己记\n打开 App 后自动识别")
        } catch {
            CaptureLog.log(.error, "capture.ios_share_queue_failed", [
                "bytes": data.count,
                "imageSha256": CaptureLog.imageHash(data),
                "error": error.localizedDescription,
            ])
            finish(success: false, message: "保存失败：\(error.localizedDescription)")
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

