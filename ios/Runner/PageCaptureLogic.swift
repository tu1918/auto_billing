import Foundation

enum PageIngressReason {
    case empty
    case tooLarge
    case privacy
}

struct PageIngressDecision {
    let allowed: Bool
    let reason: PageIngressReason?
    let payload: String
}

enum PageIngressGuard {
    static func inspect(
        lines rawLines: [String],
        rules: PageWordRules,
        enforcePrivacyWords: Bool = true
    ) -> PageIngressDecision {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let payload = lines.joined(separator: "\n")
        guard !lines.isEmpty else {
            return .rejected(.empty, payload: payload)
        }
        guard lines.count <= 400, payload.utf8.count <= 8_000 else {
            return .rejected(.tooLarge, payload: payload)
        }
        guard !enforcePrivacyWords || !rules.privacyWords.contains(where: { word in
            lines.contains(where: { $0.contains(word) })
        }) else {
            return .rejected(.privacy, payload: payload)
        }
        return PageIngressDecision(
            allowed: true,
            reason: nil,
            payload: payload
        )
    }
}

extension PageIngressDecision {
    static func rejected(
        _ reason: PageIngressReason,
        payload: String
    ) -> PageIngressDecision {
        PageIngressDecision(
            allowed: false,
            reason: reason,
            payload: payload
        )
    }
}

/// OCR / 无障碍文本的几何行已经排好，但换行与空格会随版式变化。
/// 金额上下文匹配前先把整页压缩成一行，去空格、去换行：
/// 「支付成功\n¥9.80」和「支付成功 ¥9.80」都会归一成「支付成功¥9.80」。
enum PageTextNormalizer {
    static func flatten(lines: [String]) -> String {
        lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { line in
                line.filter { character in
                    !character.isWhitespace && !character.isNewline
                }
            }
            .joined()
    }
}

/// 用户主动分享截图时的前景跳转预判：只确认画面里有没有唯一、正向的
/// 实付金额，不决定最终流水字段。真正入账仍由 Dart 解析器完成。
struct PaidAmountEvidence {
    let recognized: Bool
    let message: String
    let amountCents: Int?

    private static let rejectWords = [
        "请输入支付密码", "确认支付", "确认付款", "支付失败", "交易关闭",
        "已退还", "退款中", "待支付", "支付已取消", "已取消支付", "支付取消",
        "付款已取消", "已取消付款", "交易已取消", "交易取消", "交易已关闭",
    ]
    private static let paidAmountLabels = [
        "实付款", "实付金额", "实际付款", "实际支付", "支付金额", "付款金额",
        "交易金额", "转账金额", "收款金额", "支出金额", "收入金额", "实付",
        "支出", "收入",
    ]
    private static let originalAmountLabels = [
        "订单金额", "商品金额", "商品总价", "原价",
    ]
    private static let marketingWords = [
        "优惠", "红包", "立减", "积分", "返现", "优惠券", "代金券", "抵扣",
        "补贴", "满减", "折扣", "领券", "领取", "奖励",
    ]
    private static let otherFieldLabels = [
        "付款方式", "支付方式", "扣款方式", "付款账户", "支付账户", "支付渠道",
        "商户全称", "商户名称", "收款方全称", "收款方", "收款人", "转账给",
        "交易对方", "对方名称", "付款方全称", "付款方", "付款人",
        "支付时间", "付款时间", "交易时间", "转账时间", "完成时间",
        "创建时间", "下单时间", "交易单号", "交易号", "转账单号", "订单号",
        "订单编号", "商户单号", "商家订单号", "流水号",
    ]
    private static let allLabels = Set(
        paidAmountLabels + originalAmountLabels + otherFieldLabels
    )
    private static var orderedLabels: [String] {
        allLabels.sorted { $0.count > $1.count }
    }
    private static var orderedPaidAmountLabels: [String] {
        paidAmountLabels.sorted { $0.count > $1.count }
    }
    private static let pagePrompts = [
        "支付成功", "付款成功", "交易成功", "转账成功", "对方已收款", "已被接收",
        "收款到账", "收款成功", "已支付", "支付完成", "付款完成", "已付款",
        "等待确认收货", "充值成功",
    ]
    private static let currencyRegex = try! NSRegularExpression(
        pattern: #"(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)|([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*元"#
    )
    private static let bareAmountRegex = try! NSRegularExpression(
        pattern: #"([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#
    )
    private static let bareAmountLineRegex = try! NSRegularExpression(
        pattern: #"^[+]?[-−－]?[0-9][0-9,]*\.[0-9]{1,2}$"#
    )
    /// 标签不在行首时（例如「总优惠￥9.4实付￥21.8」），只认标签后紧跟的
    /// 货币金额，避免把同一行里的优惠金额读成实付。标签按长度倒序拼接，
    /// 同一位置优先匹配更长的标签（「实付款」先于「实付」）。
    private static let midLineLabelledRegex = try! NSRegularExpression(
        pattern: "(" + orderedPaidAmountLabels.joined(separator: "|") + ")"
            + #"[\s:：·•]*(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#
    )

    /// 压缩后的整页文本用「上下文锚点」找实付：标签、成功词或付款字段
    /// 旁边的金额才是候选；推荐位、红包和代金券里新增多少金额都不影响。
    private static let flatAmountPattern =
        #"[-−－]?([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#
    private static let flatSeparatorPattern = #"[:：·•]?"#
    private static let flatCurrencyPattern = #"(?:¥|￥)?"#
    private static let flatContextPaidAmountLabels = [
        "实付款", "实付金额", "实际付款", "实际支付", "支付金额", "付款金额",
        "交易金额", "转账金额", "收款金额", "支出金额", "收入金额", "实付",
    ]
    private static let flatAmountFieldLabels = [
        "付款方式", "支付方式", "扣款方式", "付款账户", "支付账户", "支付渠道",
        "支付时间", "付款时间", "交易时间", "完成时间", "商户全称", "商户名称",
        "收款方全称", "收款方",
    ]
    private static var orderedFlatContextPaidAmountLabels: [String] {
        flatContextPaidAmountLabels.sorted { $0.count > $1.count }
    }
    private static var orderedPagePrompts: [String] {
        pagePrompts.sorted { $0.count > $1.count }
    }
    private static var orderedFlatAmountFieldLabels: [String] {
        flatAmountFieldLabels.sorted { $0.count > $1.count }
    }
    private static let flatLabelledAmountRegex = try! NSRegularExpression(
        pattern: "(" + orderedFlatContextPaidAmountLabels.joined(separator: "|") + ")"
            + flatSeparatorPattern + flatCurrencyPattern + flatAmountPattern
    )
    private static let flatPromptAmountRegex = try! NSRegularExpression(
        pattern: "(" + orderedPagePrompts.joined(separator: "|") + ")"
            + flatSeparatorPattern + flatCurrencyPattern + flatAmountPattern
    )
    /// 金额在上下文前时必须带货币符号或「元」，避免把日期、时间和卡号
    /// 尾号当成金额。主金额在前、成功词/字段在后的页面仍能命中。
    private static let flatMoneyBeforeContextPattern =
        #"(?:(?:¥|￥)|(?=[-−－]?[0-9][0-9,]*元))"#
    private static let flatAmountBeforePromptRegex = try! NSRegularExpression(
        pattern: flatMoneyBeforeContextPattern + flatAmountPattern
            + flatSeparatorPattern + "(" + orderedPagePrompts.joined(separator: "|") + ")"
    )
    private static let flatAmountBeforeFieldRegex = try! NSRegularExpression(
        pattern: flatMoneyBeforeContextPattern + flatAmountPattern
            + flatSeparatorPattern + #"[^0-9¥￥]{0,24}("#
            + orderedFlatAmountFieldLabels.joined(separator: "|") + ")"
    )
    private static var flatContextRegexPools: [[(regex: NSRegularExpression, amountGroup: Int)]] {
        [
            [(flatLabelledAmountRegex, 2)],
            [(flatPromptAmountRegex, 2), (flatAmountBeforePromptRegex, 1)],
            [(flatAmountBeforeFieldRegex, 1)],
        ]
    }

    static func inspect(lines rawLines: [String]) -> PaidAmountEvidence {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let word = rejectWords.first(where: { word in
            lines.contains(where: { $0.contains(word) })
        }) {
            return rejected("不是支付结果页：出现「\(word)」")
        }

        // 上下文锚点优先。只要「实付 / 支付成功 / 付款方式」等稳定语义
        // 旁边能读出唯一金额，就不再依赖页面上其它金额是否唯一。
        let flatText = PageTextNormalizer.flatten(lines: lines)
        if let result = resolved(contextAnchoredAmounts(flatText)) {
            return result
        }

        let joined = joinCurrencyLines(lines)
        let labelled = labelledAmounts(joined)
        if let result = resolved(labelled) {
            return result
        }

        let currencies = plainCurrencyAmounts(joined)
        if let result = resolved(currencies) {
            return result
        }

        let bareLines = plainBareAmounts(joined)
        if let result = resolved(bareLines) {
            return result
        }
        return rejected("未识别到有效的实付金额")
    }

    private static func rejected(_ message: String) -> PaidAmountEvidence {
        PaidAmountEvidence(recognized: false, message: message, amountCents: nil)
    }

    private static func resolved(_ amounts: [Int]) -> PaidAmountEvidence? {
        let distinct = Array(Set(amounts)).sorted()
        guard !distinct.isEmpty else { return nil }
        guard distinct.count == 1, let cents = distinct.first else {
            let shown = distinct.map(moneyText).joined(separator: "、")
            return rejected("金额不唯一：\(shown)")
        }
        return PaidAmountEvidence(
            recognized: true,
            message: "已识别实付 \(moneyText(cents))",
            amountCents: cents
        )
    }

    private static func moneyText(_ cents: Int) -> String {
        String(
            format: "¥%.2f",
            locale: Locale(identifier: "en_US_POSIX"),
            Double(cents) / 100
        )
    }

    private static func joinCurrencyLines(_ lines: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if index + 1 < lines.count,
               line.hasSuffix("¥") || line.hasSuffix("￥"),
               isBareAmountLine(lines[index + 1]) {
                result.append(line + lines[index + 1])
                index += 2
            } else {
                result.append(line)
                index += 1
            }
        }
        return result
    }

    private static func labelledAmounts(_ lines: [String]) -> [Int] {
        var result: [Int] = []
        for (index, line) in lines.enumerated() {
            var matchedPrefix = false
            for label in orderedPaidAmountLabels where startsWithLabel(line, label: label) {
                let inline = stripSeparators(String(line.dropFirst(label.count)))
                let value = inline.isEmpty ? followingValue(lines, after: index) : inline
                guard let value, !value.isEmpty else { continue }
                if let amount = firstAmount(in: value) {
                    result.append(amount)
                }
                matchedPrefix = true
                break
            }
            if matchedPrefix { continue }
            // OCR 把优惠和实付挤在同一行时标签不在行首（饿了么订单页的
            // 「总优惠￥9.4实付￥21.8」），这里只取标签后紧跟的货币金额。
            result.append(contentsOf: midLineLabelledAmounts(line))
        }
        return result
    }

    private static func midLineLabelledAmounts(_ line: String) -> [Int] {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        return midLineLabelledRegex.matches(in: line, range: full).compactMap { match in
            cents(ns.substring(with: match.range(at: 2)))
        }
    }

    private static func contextAnchoredAmounts(_ flatText: String) -> [Int] {
        let ns = flatText as NSString
        let full = NSRange(location: 0, length: ns.length)
        for pool in flatContextRegexPools {
            var result: [Int] = []
            for entry in pool {
                result.append(
                    contentsOf: entry.regex.matches(in: flatText, range: full).compactMap {
                        match in
                        cents(ns.substring(with: match.range(at: entry.amountGroup)))
                    }
                )
            }
            if !result.isEmpty { return result }
        }
        return []
    }

    private static func followingValue(_ lines: [String], after index: Int) -> String? {
        guard index + 1 < lines.count else { return nil }
        let next = lines[index + 1]
        guard !isBoundary(next) else { return nil }
        return next
    }

    private static func startsWithLabel(_ line: String, label: String) -> Bool {
        guard line.hasPrefix(label) else { return false }
        if line.count == label.count { return true }
        let rest = String(line.dropFirst(label.count))
        if let first = rest.first,
           first.isWhitespace || ":：·•".contains(first) {
            return true
        }
        return !allLabels.contains { other in
            other.count > label.count && line.hasPrefix(other)
        }
    }

    private static func stripSeparators(_ text: String) -> String {
        var value = text.drop { $0.isWhitespace || ":：·•".contains($0) }
        while value.first.map({ ":：·•".contains($0) }) == true {
            value = value.dropFirst()
        }
        return String(value).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isBoundary(_ line: String) -> Bool {
        marketingWords.contains(where: line.contains)
            || rejectWords.contains(where: line.contains)
            || pagePrompts.contains(where: line.contains)
            || orderedLabels.contains(where: { startsWithLabel(line, label: $0) })
    }

    private static func firstAmount(in text: String) -> Int? {
        let currencies = currencyAmounts(text)
        if let first = currencies.first { return first }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = bareAmountRegex.firstMatch(in: text, range: range) else {
            return nil
        }
        let raw = (text as NSString).substring(with: match.range(at: 1))
        return cents(raw)
    }

    private static func currencyAmounts(_ line: String) -> [Int] {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        return currencyRegex.matches(in: line, range: full).compactMap { match in
            let prefix = ns.substring(to: match.range.location)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = prefix.last, "-−－".contains(last) { return nil }
            let group = match.range(at: 1).location == NSNotFound ? 2 : 1
            return cents(ns.substring(with: match.range(at: group)))
        }
    }

    private static func cents(_ raw: String) -> Int? {
        let value = raw.replacingOccurrences(of: ",", with: "")
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = Int(parts.first ?? ""), whole >= 0 else { return nil }
        var fraction = parts.count > 1 ? String(parts[1]) : ""
        fraction = String(fraction.prefix(2)).padding(
            toLength: 2,
            withPad: "0",
            startingAt: 0
        )
        guard let fractionValue = Int(fraction) else { return nil }
        let result = whole * 100 + fractionValue
        return result > 0 ? result : nil
    }

    private static func isNoiseLine(_ line: String) -> Bool {
        marketingWords.contains(where: line.contains)
            || originalAmountLabels.contains(where: { startsWithLabel(line, label: $0) })
    }

    private static func followsNoiseLabel(_ lines: [String], index: Int) -> Bool {
        var cursor = index - 1
        while cursor >= 0 {
            let line = lines[cursor].trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { return isNoiseLine(line) }
            cursor -= 1
        }
        return false
    }

    private static func plainCurrencyAmounts(_ lines: [String]) -> [Int] {
        var result: [Int] = []
        for (index, line) in lines.enumerated() {
            if isNoiseLine(line) || followsNoiseLabel(lines, index: index) { continue }
            result.append(contentsOf: currencyAmounts(line))
        }
        return result
    }

    private static func isBareAmountLine(_ line: String) -> Bool {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return bareAmountLineRegex.firstMatch(in: line, range: range) != nil
    }

    private static func plainBareAmounts(_ lines: [String]) -> [Int] {
        var result: [Int] = []
        for (index, line) in lines.enumerated() where isBareAmountLine(line) {
            if isNoiseLine(line) || followsNoiseLabel(lines, index: index) { continue }
            let cleaned = line.replacingOccurrences(
                of: #"[+−－-]"#,
                with: "",
                options: .regularExpression
            )
            if let value = cents(cleaned) { result.append(value) }
        }
        return result
    }
}
