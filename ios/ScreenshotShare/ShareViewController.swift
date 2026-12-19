import UIKit
import UniformTypeIdentifiers

/// 系统分享入口。截图在扩展进程内完成 OCR 与页面过滤；账单文件写进
/// App Group，等主 App 打开后走与文件选择器相同的导入、去重和解压链路。
final class ShareViewController: UIViewController {
    private let statusLabel = UILabel()
    private let openAppButton = UIButton(type: .system)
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
        openAppButton.setTitle("查看待入账", for: .normal)
        openAppButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        openAppButton.isHidden = true
        openAppButton.translatesAutoresizingMaskIntoConstraints = false
        openAppButton.addTarget(
            self,
            action: #selector(openReviewButtonTapped),
            for: .touchUpInside
        )
        view.addSubview(openAppButton)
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
            openAppButton.topAnchor.constraint(
                equalTo: statusLabel.bottomAnchor,
                constant: 14
            ),
            openAppButton.centerXAnchor.constraint(
                equalTo: view.centerXAnchor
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
                let autoOpenEnabled =
                    SharedCaptureConsent.autoOpenCaptureReviewAllowed()
                // 与快捷指令动作同一套语义：开关打开时不再看识别结果，一律
                // 直接打开 App；没识别出结果时留下原因交给 App 前台弹窗。
                let openAutomatically =
                    SharedCaptureReviewHandoff.opensAutomatically(
                        userEnabled: autoOpenEnabled
                    )
                CaptureLog.log(.info, "capture.ios_share_open_decision", [
                    "accepted": capture.accepted,
                    "openAutomatically": openAutomatically,
                    "imageSha256": capture.imageHash,
                ])
                if openAutomatically {
                    if capture.accepted {
                        SharedCaptureReviewHandoff.request(
                            openAutomatically: true
                        )
                    } else if !capture.requiresConsent {
                        SharedCaptureOutcomeNotice.record(
                            title: "截图未识别",
                            message: capture.message
                        )
                    }
                } else if capture.accepted {
                    SharedCaptureReviewHandoff.request(
                        openAutomatically: false
                    )
                }
                // 会自动打开 App 时不再发系统通知：结果由 App 前台呈现。
                let notificationPosted = openAutomatically
                    ? false
                    : await SharedCaptureNotification.postResult(
                        capture,
                        openPending: capture.accepted
                    )
                await MainActor.run {
                    if capture.requiresConsent && !openAutomatically {
                        self?.finish(
                            success: false,
                            message: "请先打开寄己记同意隐私政策"
                        )
                    } else {
                        self?.finish(
                            success: capture.accepted,
                            message: capture.accepted
                                ? (openAutomatically
                                    ? "已收到截图\n正在打开待入账…"
                                    : "已收到截图")
                                : capture.message,
                            // 失败时若系统没发出通知，就保留扩展页上的红色原因，
                            // 不能静默关闭让用户既没跳转也不知道原因。
                            autoDismiss: openAutomatically
                                || (!capture.accepted && notificationPosted)
                        )
                        if openAutomatically {
                            self?.openPendingReview(automatically: true)
                        } else if capture.accepted {
                            self?.showOpenReviewButton()
                        }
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

    @objc private func openReviewButtonTapped() {
        openPendingReview(automatically: false)
    }

    private func openPendingReview(automatically: Bool) {
        guard let context = extensionContext else { return }
        if !automatically {
            SharedCaptureReviewHandoff.markUserRequested()
        }
        openAppButton.isEnabled = false
        openAppButton.setTitle("正在打开…", for: .normal)
        let url = SharedCaptureReviewHandoff.openURL
        // 分享扩展里 extensionContext.open 通常直接返回 false，而页面会在
        // 0.7 秒后自行关闭；所以先趁扩展视图还在时走响应链拉起宿主 App。
        if openURLThroughResponderChain(url) {
            CaptureLog.log(.info, "capture.ios_share_open_result", [
                "via": "application",
                "dispatched": true,
                "automatically": automatically,
            ])
            if automatically {
                finish(success: true, message: "正在打开待入账…")
            }
            return
        }
        context.open(url) { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                CaptureLog.log(.info, "capture.ios_share_open_result", [
                    "via": "extensionContext",
                    "success": success,
                    "automatically": automatically,
                ])
                if success {
                    if automatically {
                        self.finish(
                            success: true,
                            message: "正在打开待入账…"
                        )
                    }
                    return
                }
                self.openAppButton.isHidden = false
                self.openAppButton.isEnabled = true
                self.openAppButton.setTitle(
                    "打开寄己记查看",
                    for: .normal
                )
                if automatically {
                    self.statusLabel.text = "截图已收到\n请点按钮打开待入账"
                }
            }
        }
        if automatically {
            openAppButton.isHidden = true
        } else {
            openAppButton.isHidden = false
        }
    }

    /// 扩展进程拿不到 UIApplication.shared，但 iOS 18 起响应链上可以找到
    /// UIApplication 实例，由它 open 才能真的把宿主 App 拉到前台。
    private func openURLThroughResponderChain(_ url: URL) -> Bool {
        let chain = sequence(first: self as UIResponder, next: { $0.next })
        guard let application = chain.first(where: { $0 is UIApplication })
                as? UIApplication else {
            return false
        }
        application.open(url, options: [:]) { success in
            CaptureLog.log(.info, "capture.ios_share_open_result", [
                "via": "application.open",
                "success": success,
            ])
        }
        return true
    }

    private func showOpenReviewButton() {
        openAppButton.isHidden = false
        openAppButton.isEnabled = true
        openAppButton.setTitle("查看待入账", for: .normal)
    }

    private func finish(
        success: Bool,
        message: String,
        autoDismiss: Bool = true
    ) {
        loadViewIfNeeded()
        statusLabel.text = message
        statusLabel.textColor = success ? .label : .systemRed
        CaptureLog.log(
            success ? .info : .warning,
            "capture.ios_share_finished",
            ["success": success, "message": message]
        )
        guard autoDismiss else { return }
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

