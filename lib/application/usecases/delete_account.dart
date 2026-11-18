import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 删除账户。只删除账户本身，不删除流水：相关流水会保留并继续计入
/// 收支统计，账户名仍用于展示。需要用户二次确认。
final class DeleteAccountUseCase {
  const DeleteAccountUseCase({required this.session});

  final LedgerSession session;

  Future<void> call(String accountId) async {
    final account = session.view.accounts
        .where((item) => item.id == accountId)
        .firstOrNull;
    if (account == null) throw ArgumentError('账户不存在');
    if (account.deleted) throw ArgumentError('账户已经删除');

    await session.run((tx) async {
      tx.append(
        (id, now) => AccountDeleted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: accountId,
        ),
      );
    });
  }
}
