import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 删除一笔流水：写一条删除证据，派生层重算时不再显示。
/// 导入的账单原件不动，只影响本机账本。
final class DeleteTxnUseCase {
  const DeleteTxnUseCase({required this.session});

  final LedgerSession session;

  /// 撤销删除：写一条恢复证据，派生层重新显示原流水。
  Future<void> restore(String txnId) async {
    final id = txnId.trim();
    if (id.isEmpty) throw ArgumentError('缺少流水');

    await session.run((tx) async {
      tx.append(
        (opId, now) => TxnRestored(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnId: id,
        ),
      );
    });
  }

  Future<void> call(String txnId) async {
    final id = txnId.trim();
    if (id.isEmpty) throw ArgumentError('缺少流水');

    await session.run((tx) async {
      tx.append(
        (opId, now) => TxnDeleted(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnId: id,
        ),
      );
    });
  }
}
