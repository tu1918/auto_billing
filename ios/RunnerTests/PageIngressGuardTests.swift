import Testing
@testable import Runner

struct PageIngressGuardTests {
  private let rules = PageWordRules(
    version: 1,
    privacyWords: ["密码", "验证码", "解压密码"],
    pageKinds: [:]
  )

  @Test
  func ordinaryTextWithNoPaymentKeywordStillPassesIngress() {
    let decision = PageIngressGuard.inspect(
      lines: ["今天天气 22 度", "最高 25 度"],
      rules: rules
    )

    #expect(decision.allowed)
    #expect(decision.payload.contains("22 度"))
  }

  @Test
  func passwordPageIsRejectedForPrivacy() {
    let decision = PageIngressGuard.inspect(
      lines: ["请输入支付密码", "123456"],
      rules: rules
    )

    #expect(!decision.allowed)
    #expect(decision.reason == .privacy)
  }

  @Test
  func userSharedScreenshotIsNotDroppedForPrivacyWords() {
    // 用户主动分享的截图只在本机识别，密码 / 验证码词不应让它整条丢失。
    let decision = PageIngressGuard.inspect(
      lines: ["请输入支付密码", "123456"],
      rules: rules,
      enforcePrivacyWords: false
    )

    #expect(decision.allowed)
    #expect(decision.payload.contains("123456"))
  }
}

struct PaidAmountEvidenceTests {
  @Test
  func orderDetailWithPaidLabelNeedsNoSuccessWord() {
    let evidence = PaidAmountEvidence.inspect(lines: [
      "打包中",
      "天然呆官方旗舰店 抖音旗舰",
      "¥12.99",
      "实付",
      "¥12.99",
      "订单编号",
      "6920624344693550226｜复制",
    ])

    #expect(evidence.recognized)
    #expect(evidence.amountCents == 1299)
    #expect(evidence.message.contains("¥12.99"))
  }

  @Test
  func uniqueCurrencyAmountCanProvePaidWithoutSuccessWord() {
    let evidence = PaidAmountEvidence.inspect(lines: [
      "订单详情",
      "¥8.60",
      "订单编号 1234567890",
    ])

    #expect(evidence.recognized)
    #expect(evidence.amountCents == 860)
  }

  @Test
  func discountAndPaidOnSameLineStillRecognizesPaid() {
    let evidence = PaidAmountEvidence.inspect(lines: [
      "19:14イ",
      "〈商家正在备餐",
      "预计 19:29-19:44",
      "闪购 猛味·老成都炸拌菜 ＞",
      "共1件",
      "价格明细～",
      "总优惠￥9.4实付￥21.8",
      "订单号",
      "8094140409748444434|复制",
    ])

    #expect(evidence.recognized)
    #expect(evidence.amountCents == 2180)
    #expect(evidence.message.contains("21.80"))
  }

  @Test
  func standalonePaidLineStillRecognizesPaid() {
    let evidence = PaidAmountEvidence.inspect(lines: [
      "共1件",
      "价格明细～",
      "实付¥16.7",
      "订单号",
      "8094140408758654393|复制",
    ])

    #expect(evidence.recognized)
    #expect(evidence.amountCents == 1670)
  }

  @Test
  func missingOrAmbiguousAmountDoesNotOpenApp() {
    let missing = PaidAmountEvidence.inspect(lines: ["今天天气 22 度"])
    let ambiguous = PaidAmountEvidence.inspect(lines: ["商品 ¥12.99", "合计 ¥15.00"])

    #expect(!missing.recognized)
    #expect(missing.message.contains("未识别到有效的实付金额"))
    #expect(!ambiguous.recognized)
    #expect(ambiguous.message.contains("金额不唯一"))
  }

  @Test
  func onlyRecognizedCaptureCanOpenTheApp() {
    #expect(
      !SharedCaptureReviewHandoff.opensAutomatically(
        captureAccepted: false,
        userEnabled: true
      )
    )
    #expect(
      SharedCaptureReviewHandoff.opensAutomatically(
        captureAccepted: true,
        userEnabled: true
      )
    )
    #expect(
      !SharedCaptureReviewHandoff.opensAutomatically(
        captureAccepted: true,
        userEnabled: false
      )
    )
  }

  @Test
  func explicitFailureWinsEvenWithAmount() {
    let evidence = PaidAmountEvidence.inspect(lines: ["支付失败", "实付 ¥12.99"])

    #expect(!evidence.recognized)
    #expect(evidence.message.contains("支付失败"))
  }
}
