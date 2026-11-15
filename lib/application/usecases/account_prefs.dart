import '../../ports/account_prefs.dart';

/// 「暂时忽略」未注册账户：只改本机偏好，不改账本、不影响资产，
/// 随时可以在账户页最下面的「已忽略账户」里恢复。
final class AccountPrefsUseCase {
  const AccountPrefsUseCase({required this.store});

  final AccountPrefsStore store;

  Future<Set<String>> loadIgnored() => store.loadIgnored();

  Future<Map<String, String>> loadAppDefaults() => store.loadAppDefaults();

  /// 设置一个应用（渠道或包名）的默认账户；[accountId] 为空表示恢复内置默认。
  Future<Map<String, String>> setAppDefault(
    String appKey,
    String? accountId,
  ) async {
    final key = appKey.trim();
    if (key.isEmpty) throw ArgumentError('缺少应用');
    final defaults = {...await store.loadAppDefaults()};
    if (accountId == null || accountId.trim().isEmpty) {
      defaults.remove(key);
    } else {
      defaults[key] = accountId.trim();
    }
    await store.saveAppDefaults(defaults);
    return defaults;
  }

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
