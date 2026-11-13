import '../accounts.dart';
import '../model/draft.dart';
import '../model/ledger_view.dart';

/// 对方账户能对上自己的账户时，返回它；对不上返回 null。
///
/// 小荷包必然属于本人，账户不存在时允许派生层建一个未认领账户。
/// 其他金融账户必须有已存在的账户能对上；银行卡按「银行名 + 尾号」
/// 唯一匹配，对方没尾号时只有该行恰好一张卡才匹配。
typedef OwnAccount = ({
  String accountId,
  String hint,
  String displayName,
  AccountType type,
});

final _tailPattern = RegExp(r'[（(]\s*(\d{3,6})\s*[）)]');

String? cardTailOf(String text) => _tailPattern.firstMatch(text)?.group(1);

/// 小荷包账户的写法：`支付宝小荷包(名称)` / `支付宝小荷包` / `小荷包(名称)`。
/// 「小荷包便利店」这类商户名不算，避免把消费当成账户间转账。
bool looksLikePouchAccount(String hint) {
  if (hint == '小荷包' || hint == '支付宝小荷包') return true;
  for (final prefix in const ['支付宝小荷包(', '支付宝小荷包（', '小荷包(', '小荷包（']) {
    if (hint.startsWith(prefix)) return true;
  }
  return false;
}

/// 「中国工商银行」「工商银行储蓄卡(5590)」「招商银行信用卡」都归一成银行名。
String bankNameOf(String hint) {
  var text = canonicalAccountHint(hint);
  text = text.replaceFirst(RegExp(r'[（(].*$'), '');
  text = text.replaceFirst(RegExp(r'(储蓄卡|借记卡|信用卡|银行卡)$'), '');
  final normalized = text.trim();
  return normalized.isEmpty ? canonicalAccountHint(hint) : normalized;
}

/// 银行名相同、尾号相同（对方没尾号时要求该行只有一张卡）且唯一命中。
String? bankAccountIdOf(
  String hint,
  Map<String, Account> accounts,
  String Function(String) resolve,
) {
  final bank = bankNameOf(hint);
  final tail = cardTailOf(hint);
  final candidates = <String>{};
  for (final account in accounts.values) {
    if (account.type != AccountType.bankCard) continue;
    final idHint = account.id.replaceFirst('acct:', '');
    final sameBank =
        bankNameOf(account.displayName) == bank || bankNameOf(idHint) == bank;
    if (!sameBank) continue;
    if (tail != null) {
      final accountTail = cardTailOf(account.displayName) ?? cardTailOf(idHint);
      if (accountTail != tail) continue;
    }
    candidates.add(account.id);
  }
  if (candidates.length != 1) return null;
  return resolve(candidates.single);
}

OwnAccount? ownAccountOf(
  Txn txn,
  Map<String, Account> accounts,
  String Function(String) resolve,
) {
  final raw = txn.counterparty.trim();
  if (raw.isEmpty) return null;
  final hint = canonicalAccountHint(raw);
  if (hint.isEmpty || hint == '/') return null;

  final type = accountTypeOf(hint);
  if (type == AccountType.other) return null;
  if (type == AccountType.savingsPouch && !looksLikePouchAccount(hint)) {
    return null;
  }

  final directId = resolve(accountIdOf(hint));
  if (directId == txn.accountId) return null;
  final direct = accounts[directId];
  if (direct != null) {
    return (
      accountId: direct.id,
      hint: hint,
      displayName: direct.displayName,
      type: direct.type,
    );
  }

  if (type == AccountType.savingsPouch) {
    return (accountId: directId, hint: hint, displayName: hint, type: type);
  }

  if (type == AccountType.bankCard) {
    final bankId = bankAccountIdOf(raw, accounts, resolve);
    if (bankId == null || bankId == txn.accountId) return null;
    final account = accounts[bankId];
    if (account == null) return null;
    return (
      accountId: account.id,
      hint: hint,
      displayName: account.displayName,
      type: account.type,
    );
  }

  // 其余金融账户只认已存在的账户，不凭一个名字新建，避免多出重复账户。
  return null;
}
