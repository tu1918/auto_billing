import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 把两个资金位置合并成一个逻辑账户。合并只写一条 AccountMerged 证据，
/// 派生层负责把流水、认领与欠条重映射到目标账户。
final class MergeAccountsUseCase {
  const MergeAccountsUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required String fromAccountId,
    required String intoAccountId,
  }) async {
    if (fromAccountId == intoAccountId) {
      throw ArgumentError('不能把账户合并到它自己');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => AccountMerged(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: fromAccountId,
          intoAccountId: intoAccountId,
        ),
      );
    });
  }
}
