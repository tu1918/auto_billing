import '../../ports/account_prefs.dart';

/// 「暂时忽略」未注册账户：只改本机偏好，不改账本、不影响资产，
/// 随时可以在账户管理里恢复。
final class AccountPrefsUseCase {
  const AccountPrefsUseCase({required this.store});

  final AccountPrefsStore store;

  Future<Set<String>> loadIgnored() => store.loadIgnored();

  Future<Set<String>> setIgnored(
    String accountId, {
    required bool ignored,
  }) async {
    final ids = {...await store.loadIgnored()};
    if (ignored) {
      ids.add(accountId);
    } else {
      ids.remove(accountId);
    }
    await store.saveIgnored(ids);
    return ids;
  }
}
