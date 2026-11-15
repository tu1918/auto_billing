/// 账户列表的本地偏好：暂时忽略的未注册账户，以及按应用配置的默认账户。
/// 只影响列表展示与未读流水落账户，不进账本、不影响资产。
abstract interface class AccountPrefsStore {
  Future<Set<String>> loadIgnored();

  Future<void> saveIgnored(Set<String> accountIds);

  /// 应用（渠道或包名）→ 默认账户 id。
  Future<Map<String, String>> loadAppDefaults();

  Future<void> saveAppDefaults(Map<String, String> defaults);
}
