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
}
