/// 账户列表的本地偏好：暂时忽略的未注册账户。
/// 只影响列表展示，不进账本、不影响资产。
abstract interface class AccountPrefsStore {
  Future<Set<String>> loadIgnored();

  Future<void> saveIgnored(Set<String> accountIds);
}
