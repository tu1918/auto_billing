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

  @Test
  func onlyAcceptedCaptureCanAutoOpenReview() {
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
}
