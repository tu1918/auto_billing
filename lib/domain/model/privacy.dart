/// 隐私政策版本。政策文本或处理规则变化时递增，用户需要重新阅读并同意。
const String privacyPolicyVersion = '2026-11-18';

/// 已经取得的一次隐私同意。
///
/// [acceptedAt] 是对隐私政策的一般同意；[sensitiveAcceptedAt] 是对交易流水、
/// 银行短信与支付页面文字等敏感个人信息的单独同意，两者缺一不可。
final class PrivacyConsent {
  const PrivacyConsent({
    required this.policyVersion,
    required this.acceptedAt,
    required this.sensitiveAcceptedAt,
  });

  final String policyVersion;
  final DateTime acceptedAt;
  final DateTime sensitiveAcceptedAt;

  bool covers(String version) => policyVersion == version;
}
