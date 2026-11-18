import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 确认两条反向流水是同一笔资金转移的两端。
final class ConfirmTransferUseCase {
  const ConfirmTransferUseCase({required this.session});

  final LedgerSession session;

  Future<void> call(List<String> txnIds) async {
    final ids = {for (final id in txnIds) id.trim()}
      ..removeWhere((id) => id.isEmpty);
    if (ids.length < 2) throw ArgumentError('至少两条流水才能配对转账');
    await session.run((tx) async {
      tx.append(
        (id, now) => TransferConfirmed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnIds: ids.toList()..sort(),
        ),
      );
    });
  }
}
