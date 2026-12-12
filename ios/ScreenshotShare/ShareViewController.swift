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
        guard let provider = attachments.first(where: { provider in
            provider.hasItemConformingToTypeIdentifier(
                UTType.image.identifier
            )
        }) else {
            finish(success: false, message: "没有可记录的图片")
            return
        }

        provider.loadDataRepresentation(
            forTypeIdentifier: UTType.image.identifier
        ) { [weak self] data, _ in
            DispatchQueue.main.async {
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
            finish(success: false, message: "保存失败：\(error.localizedDescription)")
        }
    }

    private func finish(success: Bool, message: String) {
        loadViewIfNeeded()
        statusLabel.text = message
        statusLabel.textColor = success ? .label : .systemRed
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

