import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 确认一组「疑似同一笔」的流水是同一笔。合并细节由派生层决定：
/// 保留最早一条，来源与平台取并集，字段按显式程度取。
final class ConfirmTxnMergeUseCase {
  const ConfirmTxnMergeUseCase({required this.session});

  final LedgerSession session;

  Future<void> call(List<String> txnIds) async {
    final ids = _normalize(txnIds);
    await session.run((tx) async {
      tx.append(
        (id, now) => TxnMergeConfirmed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnIds: ids,
        ),
      );
    });
  }
}

/// 判定一组「疑似同一笔」的流水各自是真实的，保留原样并不再提示。
final class RejectTxnMergeUseCase {
  const RejectTxnMergeUseCase({required this.session});

  final LedgerSession session;

  Future<void> call(List<String> txnIds) async {
    final ids = _normalize(txnIds);
    await session.run((tx) async {
      tx.append(
        (id, now) => TxnMergeRejected(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnIds: ids,
        ),
      );
    });
  }
}

List<String> _normalize(List<String> txnIds) {
  final ids = {for (final id in txnIds) id.trim()}
    ..removeWhere((id) => id.isEmpty);
  if (ids.length < 2) throw ArgumentError('至少两条流水才能判断是否同一笔');
  return ids.toList()..sort();
}
