import UIKit
import UniformTypeIdentifiers

/// 系统分享入口。截图在扩展进程内完成 OCR 与页面过滤；账单文件写进
/// App Group，等主 App 打开后走与文件选择器相同的导入、去重和解压链路。
final class ShareViewController: UIViewController {
    private let statusLabel = UILabel()
    private let supportedBillExtensions = [
        "zip", "csv", "xlsx", "pdf",
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
    }

    override func beginRequest(with context: NSExtensionContext) {
        super.beginRequest(with: context)
        receiveFirstAttachment(from: context)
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

    private func receiveFirstAttachment(from context: NSExtensionContext) {
        let attachments: [NSItemProvider] = context.inputItems.compactMap {
            ($0 as? NSExtensionItem)?.attachments
        }.flatMap { $0 }
        let imageProvider = attachments.first(where: { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        })
        CaptureLog.log(.info, "capture.ios_share_received", [
            "attachmentCount": attachments.count,
            "hasImage": imageProvider != nil,
            "hasBillFile": attachments.contains(where: {
                billTypeIdentifier(for: $0) != nil
            }),
        ])
        if let imageProvider {
            loadImage(from: imageProvider)
            return
        }
        let providers = attachments.filter { billTypeIdentifier(for: $0) != nil }
        guard !providers.isEmpty else {
            finish(success: false, message: "没有可导入的账单文件")
            return
        }
        loadBillFiles(from: providers)
    }

    private func loadImage(from provider: NSItemProvider) {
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

    private func loadBillFiles(
        from providers: [NSItemProvider],
        index: Int = 0,
        loaded: [(fileName: String, data: Data)] = []
    ) {
        guard index < providers.count else {
            prepareBillFiles(loaded)
            return
        }
        let provider = providers[index]
        guard let typeIdentifier = billTypeIdentifier(for: provider) else {
            loadBillFiles(from: providers, index: index + 1, loaded: loaded)
            return
        }
        provider.loadFileRepresentation(
            forTypeIdentifier: typeIdentifier
        ) { [weak self] url, error in
            var next = loaded
            if let url,
               let data = try? Data(contentsOf: url),
               !data.isEmpty {
                let fileName = provider.suggestedName
                    ?? url.lastPathComponent
                next.append((fileName, data))
            } else if let error {
                CaptureLog.log(.warning, "capture.ios_bill_share_read_failed", [
                    "error": error.localizedDescription,
                ])
            }
            DispatchQueue.main.async {
                self?.loadBillFiles(
                    from: providers,
                    index: index + 1,
                    loaded: next
                )
            }
        }
    }

    private func prepareBillFiles(
        _ files: [(fileName: String, data: Data)]
    ) {
        guard !files.isEmpty else {
            finish(success: false, message: "账单文件无法读取")
            return
        }
        statusLabel.text = "正在保存账单…"
        let capturedAt = Date()
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                var saved = 0
                var lastError: Error?
                for file in files {
                    do {
                        _ = try SharedBillQueue.enqueue(
                            file.data,
                            fileName: file.fileName,
                            at: capturedAt
                        )
                        saved += 1
                    } catch {
                        lastError = error
                        CaptureLog.log(
                            .warning,
                            "capture.ios_bill_share_queue_failed",
                            [
                                "file": file.fileName,
                                "bytes": file.data.count,
                                "error": error.localizedDescription,
                            ]
                        )
                    }
                }
                return (saved: saved, error: lastError)
            }.value

            await SharedCaptureNotification.postBillResult(
                fileCount: result.saved,
                failed: result.saved == 0
            )
            await MainActor.run {
                guard let self else { return }
                if result.saved > 0 {
                    self.finish(
                        success: true,
                        message: result.saved == 1
                            ? "账单已收到\n打开 App 后自动导入"
                            : "已收到 \(result.saved) 份账单\n打开 App 后自动导入"
                    )
                } else {
                    self.finish(
                        success: false,
                        message: result.error?.localizedDescription
                            ?? "没有可导入的账单文件"
                    )
                }
            }
        }
    }

    private func billTypeIdentifier(
        for provider: NSItemProvider
    ) -> String? {
        var types = [
            UTType.zip,
            UTType.commaSeparatedText,
            UTType.pdf,
            UTType.plainText,
            UTType.data,
        ]
        if let xlsx = UTType(filenameExtension: "xlsx") {
            types.insert(xlsx, at: 2)
        }
        guard let type = types.first(where: {
            provider.hasItemConformingToTypeIdentifier($0.identifier)
        }) else {
            return nil
        }
        if type == .data || type == .plainText {
            let name = provider.suggestedName ?? ""
            let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
            guard supportedBillExtensions.contains(ext) else {
                return nil
            }
        }
        return type.identifier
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

