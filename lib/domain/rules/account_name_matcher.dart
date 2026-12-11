import '../model/ledger_view.dart';

/// 一次账户名命中。`accountHint` 写进流水后，派生层会解析回同一个账户。
final class AccountNameMatch {
  const AccountNameMatch({required this.name, required this.accountHint});

  final String name;
  final String accountHint;
}

/// 用账本里已有的账户名在页面文字里做贪婪匹配：最长账户名优先。
///
/// 收银台显示的账户文案格式各家不同（「工商银行储蓄卡(5590)」「工行」），
/// 写死银行名不可靠；用户自己登记的账户名才是匹配依据。
final class AccountNameMatcher {
  AccountNameMatcher(Iterable<Account> accounts) {
    for (final account in accounts) {
      if (!account.claimed || account.deleted) continue;
      final name = account.displayName.trim();
      if (name.isEmpty) continue;
      _entries.add(AccountNameMatch(name: name, accountHint: _hintOf(account)));
    }
    _entries.sort((left, right) {
      final byLength = right.name.length.compareTo(left.name.length);
      return byLength != 0 ? byLength : left.name.compareTo(right.name);
    });
  }

  final _entries = <AccountNameMatch>[];

  bool get isEmpty => _entries.isEmpty;

  AccountNameMatch? match(String text) {
    if (text.isEmpty) return null;
    for (final entry in _entries) {
      if (text.contains(entry.name)) return entry;
    }
    return null;
  }

  static String _hintOf(Account account) => account.id.startsWith('acct:')
      ? account.id.substring('acct:'.length)
      : account.displayName;
}
