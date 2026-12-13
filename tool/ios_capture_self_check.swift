import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        print("PASS \(message)")
        return
    }
    FileHandle.standardError.write(Data("FAIL \(message)\n".utf8))
    exit(1)
}

@main
enum SelfCheck {
    static func main() throws {
let rulesURL = URL(fileURLWithPath: CommandLine.arguments[1])
let rules = try PageWordRules.load(from: rulesURL)

let wechat = PageCaptureLogic.decide(
    lines: [
        "微信支付",
        "支付成功",
        "¥23.00",
        "付款方式 零钱",
        "支付时间 2026-11-21 14:32:05",
    ],
    hint: "wechat",
    rules: rules
)
expect(wechat.accepted, "微信支付成功页应放行")
expect(wechat.sourceKey == "ios.manual", "iOS 手动页来源 key")
expect(wechat.captureSource == "page", "手动页走通用 page 事件")
expect(wechat.pageKind == "result", "微信支付成功页类型")

let transfer = PageCaptureLogic.decide(
    lines: ["微信转账", "转账给 小王", "¥8.88", "收款时间 2026-11-21 10:00"],
    hint: "wechat",
    rules: rules
)
expect(transfer.accepted, "转账详情应放行")
expect(transfer.pageKind == "transferDetail", "转账详情类型")

let unknownSource = PageCaptureLogic.decide(
    lines: ["支付成功", "¥23.00", "支付时间 2026-11-21 14:32:05"],
    hint: nil,
    rules: rules
)
expect(unknownSource.accepted, "来源不明的手动页不能在传输层丢弃")
expect(unknownSource.captureSource == "page", "来源不明仍走通用解析")

let allBillsEntry = PageCaptureLogic.decide(
    lines: ["微信支付", "全部账单", "支付成功", "¥23.00"],
    hint: "wechat",
    rules: rules
)
expect(allBillsEntry.accepted, "详情页上的「全部账单」入口应放行")
expect(allBillsEntry.pageKind == "result", "全部账单入口不改变页面类型")

let password = PageCaptureLogic.decide(
    lines: ["支付宝", "支付成功", "¥23.00", "请输入支付密码"],
    hint: "alipay",
    rules: rules
)
expect(!password.accepted, "密码页不能入队")
expect(password.reason == .privacy, "密码页拒绝原因")

let duplicateRoot = FileManager.default.temporaryDirectory
    .appendingPathComponent("flowledger-ios-self-check-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: duplicateRoot) }
let store = CaptureEventStore(root: duplicateRoot)
let first = try store.enqueue(
    captureSource: wechat.captureSource,
    payload: wechat.payload,
    occurredAt: Date(timeIntervalSince1970: 1_763_184_127),
    meta: [
        "package": wechat.sourceKey,
        "pageKind": wechat.pageKind,
        "imageSha256": "same-image",
        "sourceHint": "wechat",
        "manual": "true",
        "hintConfidence": "high",
    ]
)
expect(first != nil, "首张截图应写入 page 队列")
let duplicate = try store.enqueue(
    captureSource: wechat.captureSource,
    payload: wechat.payload,
    occurredAt: Date(timeIntervalSince1970: 1_763_184_200),
    meta: [
        "package": wechat.sourceKey,
        "pageKind": wechat.pageKind,
        "imageSha256": "same-image",
        "sourceHint": "wechat",
        "manual": "true",
        "hintConfidence": "high",
    ]
)
expect(duplicate == nil, "十分钟内同图同类型应去重")

let firstURL = try XCTUnwrapForSelfCheck(first)
expect(firstURL.path.contains("/page/pending/"), "文件写入 page/pending")
expect(firstURL.lastPathComponent.hasSuffix(".json"), "队列文件使用 JSON")
let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: firstURL))
let object = raw as? [String: Any]
expect(object?["source"] as? String == "page", "JSON source 与通用解析契约一致")
expect(object?["occurredAtMs"] as? Int == 1_763_184_127_000, "JSON 毫秒时间")
expect((object?["meta"] as? [String: String])?["pageKind"] == "result", "JSON meta")

let smsURL = try store.enqueue(
    captureSource: "bankSms",
    payload: "【银行】您尾号1234账户支出23.00元，余额100.00元",
    occurredAt: Date(timeIntervalSince1970: 1_763_184_300),
    meta: ["sender": "银行"]
)
expect(smsURL != nil, "银行短信应写入 sms 队列")
expect(smsURL?.path.contains("/sms/pending/") == true, "短信目录为 sms/pending")

print("iOS capture self-check passed")
    }
}

private func XCTUnwrapForSelfCheck<T>(_ value: T?) throws -> T {
    guard let value else {
        throw NSError(domain: "SelfCheck", code: 1)
    }
    return value
}
