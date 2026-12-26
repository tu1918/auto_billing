import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

final class IosCapturePlugin: NSObject {
    private let messenger: FlutterBinaryMessenger
    private var eventSink: FlutterEventSink?
    private var notificationChannel: FlutterMethodChannel?
    private var pendingTxnId: String?
    private var pendingDocumentResult: FlutterResult?
    private var pendingDocumentMode: DocumentMode?
    private var pendingScreenshotResult: FlutterResult?
    private var pendingBackgroundResult: FlutterResult?
    private let sharedScreenshotImporter = SharedScreenshotImporter()

    /// 「支付截图快捷指令」的 iCloud 共享链接。打开后快捷指令 App 直接显示
    /// 「添加快捷指令」页；这条快捷指令是「获取当前 App → 全屏幕截屏 → 寄己记识别」。
    private static let paymentScreenshotShortcutURL = URL(
        string: "https://www.icloud.com/shortcuts/8d7ac95839044b0584bcc7999130ab63"
    )!

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
    }

    func register() {
        let captureEvents = FlutterEventChannel(
            name: "flowledger/capture_events",
            binaryMessenger: messenger
        )
        captureEvents.setStreamHandler(self)

        let device = FlutterMethodChannel(
            name: "flowledger/ios_device",
            binaryMessenger: messenger
        )
        device.setMethodCallHandler { [weak self] call, result in
            self?.handleDevice(call, result: result)
        }

        let notification = FlutterMethodChannel(
            name: "flowledger/ios_notification",
            binaryMessenger: messenger
        )
        notificationChannel = notification
        notification.setMethodCallHandler { [weak self] call, result in
            self?.handleNotification(call, result: result)
        }
        UNUserNotificationCenter.current().delegate = self

        CaptureLog.log(.info, "capture.ios_plugin_registered")
        SharedCaptureConsent.mirrorFromAppContainer()
        observeSharedScreenshots()
    }

    private func observeSharedScreenshots() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(importSharedScreenshots),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func importSharedScreenshots() {
        CaptureLog.log(.info, "capture.ios_foreground_import_requested")
        sharedScreenshotImporter.importPendingIfNeeded()
    }

    private func handleDevice(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "saveFile":
            saveFile(args["path"] as? String, result: result)
        case "shareFile":
            shareFile(args["path"] as? String, result: result)
        case "pickFile":
            pickDocument(.json, result: result)
        case "pickThemePack":
            pickDocument(.theme, result: result)
        case "pickBackgroundImage":
            pickBackgroundImage(result: result)
        case "importScreenshot":
            pickScreenshot(result: result)
        case "takePendingCaptureReview":
            result(SharedCaptureReviewHandoff.consume())
        case "pickBillFile":
            pickDocument(.bill, result: result)
        case "pendingSharedBillFiles":
            let files = (try? SharedBillQueue.pending()) ?? []
            result(files.map { file in
                [
                    "id": file.id,
                    "fileName": file.fileName,
                    "receivedAtMs": Int64(
                        file.receivedAt.timeIntervalSince1970 * 1_000
                    ),
                    "bytes": FlutterStandardTypedData(bytes: file.bytes),
                ]
            })
        case "ackSharedBillFiles":
            let ids = (args["ids"] as? [String]) ?? []
            SharedBillQueue.discard(ids)
            result(true)
        case "openAppSettings":
            guard let url = URL(string: UIApplication.openSettingsURLString) else {
                result(FlutterError(code: "settings_failed", message: nil, details: nil))
                return
            }
            UIApplication.shared.open(url)
            result(nil)
        case "openUrl":
            guard let raw = args["url"] as? String,
                  let url = URL(string: raw),
                  url.scheme == "https" || url.scheme == "http"
            else {
                result(false)
                return
            }
            UIApplication.shared.open(url) { opened in result(opened) }
        case "openShortcuts":
            guard let url = URL(string: "shortcuts://") else {
                result(FlutterError(code: "shortcuts_failed", message: nil, details: nil))
                return
            }
            UIApplication.shared.open(url)
            result(nil)
        case "openPaymentShortcutSetup":
            UIApplication.shared.open(Self.paymentScreenshotShortcutURL)
            result(nil)
        case "captureLogPath":
            result(CaptureLog.sharedLogURL?.path)
        case "mirrorPrivacyConsent":
            SharedCaptureConsent.mirror(args)
            result(true)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func handleNotification(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult
    ) {
        let args = call.arguments as? [String: Any] ?? [:]
        let center = UNUserNotificationCenter.current()
        switch call.method {
        case "status":
            center.getNotificationSettings { settings in
                DispatchQueue.main.async {
                    result([
                        "supported": true,
                        "granted": settings.authorizationStatus == .authorized
                            || settings.authorizationStatus == .provisional,
                    ])
                }
            }
        case "requestPermission":
            center.requestAuthorization(options: [.alert, .badge, .sound]) {
                granted, _ in
                DispatchQueue.main.async { result(granted) }
            }
        case "openSettings":
            guard let url = URL(string: UIApplication.openSettingsURLString) else {
                result(nil)
                return
            }
            UIApplication.shared.open(url)
            result(nil)
        case "notify":
            let count = args["count"] as? Int ?? 0
            let txnId = args["txnId"] as? String
            post(
                title: "发现 \(count) 笔新流水",
                body: "打开寄己记确认",
                txnId: txnId,
                result: result
            )
        case "notifyAccountConfirm":
            let count = args["count"] as? Int ?? 0
            let txnId = args["txnId"] as? String
            post(
                title: "有 \(count) 笔流水待补账户",
                body: "打开寄己记选择出账账户",
                txnId: txnId,
                result: result
            )
        case "notifyTransfer":
            post(
                title: args["title"] as? String ?? "微信转账有更新",
                body: args["body"] as? String ?? "",
                txnId: nil,
                result: result
            )
        case "notifyBillPassword":
            post(
                title: args["title"] as? String ?? "解压码已识别",
                body: args["body"] as? String ?? "",
                txnId: nil,
                result: result
            )
        case "notifyCaptureMissed":
            post(
                title: "未识别到流水",
                body: "这张截图里没有识别到可入账的流水，可以重新截图再试",
                txnId: nil,
                result: result
            )
        case "pendingTxn":
            let value = pendingTxnId
            pendingTxnId = nil
            result(value)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func post(
        title: String,
        body: String,
        txnId: String?,
        result: @escaping FlutterResult
    ) {
        guard !title.isEmpty else {
            result(false)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let txnId, !txnId.isEmpty {
            content.userInfo = ["txnId": txnId]
        }
        let request = UNNotificationRequest(
            identifier: "flowledger-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            DispatchQueue.main.async { result(error == nil) }
        }
    }

    private func pickDocument(
        _ mode: DocumentMode,
        result: @escaping FlutterResult
    ) {
        guard pendingDocumentResult == nil else {
            result(FlutterError(code: "busy", message: "已有文件选择在进行", details: nil))
            return
        }
        guard let presenter = topViewController() else {
            result(FlutterError(code: "no_view", message: "无法打开文件面板", details: nil))
            return
        }
        pendingDocumentResult = result
        pendingDocumentMode = mode
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: mode.contentTypes,
            asCopy: true
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    private func pickBackgroundImage(result: @escaping FlutterResult) {
        guard pendingBackgroundResult == nil else {
            result(FlutterError(code: "busy", message: "已有图片选择在进行", details: nil))
            return
        }
        guard let presenter = topViewController() else {
            result(FlutterError(code: "no_view", message: "无法打开相册", details: nil))
            return
        }
        pendingBackgroundResult = result
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func pickScreenshot(result: @escaping FlutterResult) {
        guard pendingScreenshotResult == nil else {
            result(FlutterError(code: "busy", message: "已有截图导入在进行", details: nil))
            return
        }
        guard let presenter = topViewController() else {
            result(FlutterError(code: "no_view", message: "无法打开相册", details: nil))
            return
        }
        pendingScreenshotResult = result
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func saveFile(_ path: String?, result: @escaping FlutterResult) {
        guard let path, FileManager.default.fileExists(atPath: path),
              let presenter = topViewController() else {
            result(false)
            return
        }
        let picker = UIDocumentPickerViewController(
            forExporting: [URL(fileURLWithPath: path)],
            asCopy: true
        )
        picker.delegate = self
        presenter.present(picker, animated: true)
        result(true)
    }

    private func shareFile(_ path: String?, result: @escaping FlutterResult) {
        guard let path, FileManager.default.fileExists(atPath: path),
              let presenter = topViewController() else {
            result(false)
            return
        }
        let controller = UIActivityViewController(
            activityItems: [URL(fileURLWithPath: path)],
            applicationActivities: nil
        )
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
        }
        presenter.present(controller, animated: true)
        result(true)
    }

    private func readDocument(_ url: URL, mode: DocumentMode) -> Data? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if mode == .theme && data.count > 25 * 1024 * 1024 {
            return nil
        }
        if mode == .bill && data.count > SharedBillQueue.maxBytes {
            return nil
        }
        return data
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap {
            $0 as? UIWindowScene
        }
        var controller = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }

    private enum DocumentMode {
        case json
        case theme
        case bill

        var contentTypes: [UTType] {
            switch self {
            case .json: return [.json, .plainText, .data]
            case .theme: return [.zip, .json, .plainText, .data]
            case .bill:
                var types: [UTType] = [
                    .zip,
                    .commaSeparatedText,
                    .pdf,
                    .plainText,
                    .data,
                ]
                if let xlsx = UTType(
                    filenameExtension: "xlsx"
                ) {
                    types.append(xlsx)
                }
                return types
            }
        }
    }
}

extension IosCapturePlugin: FlutterStreamHandler {
    func onListen(
        withArguments arguments: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        eventSink = events
        CaptureLog.log(.info, "capture.ios_events_channel_listening")
        CaptureSignalCenter.shared.setHandler { [weak self] queue in
            DispatchQueue.main.async {
                CaptureLog.log(.info, "capture.ios_signal_forwarded", ["queue": queue])
                self?.eventSink?(["queue": queue])
            }
        }
        sharedScreenshotImporter.importPendingIfNeeded()
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        CaptureSignalCenter.shared.setHandler(nil)
        CaptureLog.log(.info, "capture.ios_events_channel_cancelled")
        return nil
    }
}

extension IosCapturePlugin: UIDocumentPickerDelegate {
    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard let result = pendingDocumentResult,
              let mode = pendingDocumentMode else {
            return
        }
        pendingDocumentResult = nil
        pendingDocumentMode = nil
        guard let url = urls.first, let data = readDocument(url, mode: mode) else {
            result(FlutterError(code: "pick_failed", message: "无法读取文件", details: nil))
            return
        }
        if mode == .bill {
            result([
                "id": UUID().uuidString,
                "fileName": url.lastPathComponent,
                "receivedAtMs": Int64(Date().timeIntervalSince1970 * 1_000),
                "bytes": FlutterStandardTypedData(bytes: data),
            ])
        } else if mode == .json {
            result(String(data: data, encoding: .utf8))
        } else {
            result(FlutterStandardTypedData(bytes: data))
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingDocumentResult?(nil)
        pendingDocumentResult = nil
        pendingDocumentMode = nil
    }
}

extension IosCapturePlugin: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        CaptureLog.log(.info, "capture.ios_photo_picker_finished", [
            "resultCount": results.count,
        ])
        let screenshotResult = pendingScreenshotResult
        let backgroundResult = pendingBackgroundResult
        pendingScreenshotResult = nil
        pendingBackgroundResult = nil

        guard let provider = results.first?.itemProvider else {
            screenshotResult?(nil)
            backgroundResult?(nil)
            return
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
            let error = FlutterError(code: "pick_failed", message: "选择内容不是图片", details: nil)
            screenshotResult?(error)
            backgroundResult?(error)
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) {
            data, error in
            CaptureLog.log(
                data == nil ? .error : .debug,
                "capture.ios_photo_picker_image_loaded",
                [
                    "bytes": data?.count ?? 0,
                    "imageSha256": CaptureLog.imageHash(data),
                    "error": error?.localizedDescription ?? "",
                ]
            )
            guard let data, error == nil else {
                DispatchQueue.main.async {
                    let pickError = FlutterError(
                        code: "pick_failed", message: "无法读取图片", details: nil
                    )
                    screenshotResult?(pickError)
                    backgroundResult?(pickError)
                }
                return
            }
            if let backgroundResult {
                DispatchQueue.main.async {
                    backgroundResult(FlutterStandardTypedData(bytes: data))
                }
                return
            }
            Task {
                let outcome = await PageCaptureService.shared.recordScreenshot(
                    data,
                    entry: "photoPicker"
                )
                let payload: [String: Any] = [
                    "accepted": outcome.accepted,
                    "duplicate": outcome.duplicate,
                    "message": outcome.message,
                ]
                DispatchQueue.main.async { screenshotResult?(payload) }
            }
        }
    }
}

extension IosCapturePlugin: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let txnId = response.notification.request.content.userInfo["txnId"] as? String
        if let txnId, !txnId.isEmpty {
            pendingTxnId = txnId
            notificationChannel?.invokeMethod("openTxn", arguments: txnId) {
                [weak self] _ in
                self?.pendingTxnId = nil
            }
        }
        completionHandler()
    }
}
