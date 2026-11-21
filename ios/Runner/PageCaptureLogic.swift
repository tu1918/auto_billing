import Foundation

enum CaptureRejectReason: String {
    case empty
    case tooLarge
    case privacy
    case history
    case noSource
    case noSuccessWord
    case noNumber
    case noDetailFields
}

struct PageCaptureDecision {
    let accepted: Bool
    let reason: CaptureRejectReason?
    let payload: String
    let sourceKey: String
    let captureSource: String
    let pageKind: String
    let hintConfidence: String

    var sourcePackage: String { sourceKey }
}

enum PageCaptureLogic {
    private static let resultActionWords = [
        "完成", "回首页", "返回商家", "返回首页", "完成并返回",
    ]
    private static let orderLabels = [
        "交易单号", "交易号", "转账单号", "订单号", "订单编号",
        "商户单号", "商家订单号", "流水号",
    ]
    private static let timeLabels = [
        "支付时间", "付款时间", "交易时间", "转账时间", "完成时间", "创建时间",
    ]
    private static let methodLabels = [
        "付款方式", "支付方式", "交易方式", "扣款方式", "付款账户",
        "支付账户", "支付渠道", "收款方式",
    ]

    static func decide(
        lines rawLines: [String],
        hint: String?,
        rules: PageWordRules
    ) -> PageCaptureDecision {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let payload = lines.joined(separator: "\n")
        let empty = PageCaptureDecision(
            accepted: false,
            reason: .empty,
            payload: payload,
            sourceKey: "",
            captureSource: "page",
            pageKind: "unknown",
            hintConfidence: "low"
        )
        guard !lines.isEmpty else { return empty }

        let tooLarge = lines.count > 400 || payload.utf8.count > 8_000
        guard !tooLarge else { return rejected(.tooLarge, payload: payload) }
        guard !rules.privacyWords.contains(where: { word in
            lines.contains(where: { $0.contains(word) })
        }) else {
            return rejected(.privacy, payload: payload)
        }
        guard !lines.prefix(6).contains(where: { $0.contains("全部账单") }) else {
            return rejected(.history, payload: payload)
        }
        guard let source = rules.source(in: lines, hint: hint) else {
            return rejected(.noSource, payload: payload)
        }

        let pageKind = kindOf(lines: lines, rules: rules)
        let hasNumber = lines.contains(where: { $0.rangeOfCharacter(from: .decimalDigits) != nil })
        guard hasNumber else {
            return rejected(.noNumber, payload: payload, source: source, kind: pageKind)
        }

        let hasSuccess = rules.successWords.contains(where: { word in
            lines.contains(where: { $0.contains(word) })
        })
        switch pageKind {
        case "result":
            guard hasSuccess else {
                return rejected(.noSuccessWord, payload: payload, source: source, kind: pageKind)
            }
        case "detail":
            guard hasDetailFields(lines) else {
                return rejected(.noDetailFields, payload: payload, source: source, kind: pageKind)
            }
        case "transferDetail":
            break
        default:
            return rejected(.noSuccessWord, payload: payload, source: source, kind: pageKind)
        }

        return PageCaptureDecision(
            accepted: true,
            reason: nil,
            payload: payload,
            sourceKey: source.package,
            captureSource: captureSource(source.key),
            pageKind: pageKind,
            hintConfidence: source.confidence
        )
    }

    private static func kindOf(lines: [String], rules: PageWordRules) -> String {
        let transferWords = rules.pageKinds["transferDetail"] ?? []
        if lines.contains(where: { line in
            transferWords.contains(where: { line.contains($0) })
        }) {
            return "transferDetail"
        }

        let detailWords = rules.pageKinds["detail"] ?? []
        let first = lines.first ?? ""
        if detailWords.contains(where: { first.hasPrefix($0) }) && hasDetailFields(lines) {
            return "detail"
        }

        if lines.contains(where: { line in
            resultActionWords.contains(where: { action in
                line == action || line.hasPrefix("\(action) ")
            })
        }) {
            return "result"
        }
        return "result"
    }

    private static func hasDetailFields(_ lines: [String]) -> Bool {
        let hasOrder = lines.contains { line in
            orderLabels.contains(where: { line.hasPrefix($0) })
        }
        if hasOrder { return true }
        let hasTime = lines.contains { line in
            timeLabels.contains(where: { line.hasPrefix($0) })
        }
        let hasMethod = lines.contains { line in
            methodLabels.contains(where: { line.hasPrefix($0) })
        }
        return hasTime && hasMethod
    }

    private static func captureSource(_ key: String) -> String {
        switch key {
        case "wechat": return "wechatPage"
        case "alipay": return "alipayPage"
        default: return "page"
        }
    }

    private static func rejected(
        _ reason: CaptureRejectReason,
        payload: String,
        source: SourceMatch? = nil,
        kind: String = "unknown"
    ) -> PageCaptureDecision {
        PageCaptureDecision(
            accepted: false,
            reason: reason,
            payload: payload,
            sourceKey: source?.package ?? "",
            captureSource: "page",
            pageKind: kind,
            hintConfidence: source?.confidence ?? "low"
        )
    }
}
