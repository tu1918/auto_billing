import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 人工确认若干流水是同一笔。可以合并任意两笔，不受金额、账户、
/// 方向或自动分组限制；[keepTxnId] 指定保留哪一笔，来源与平台取并集。
/// 没有指定时沿用旧行为，保留最早一条。
final class ConfirmTxnMergeUseCase {
  const ConfirmTxnMergeUseCase({required this.session});

  final LedgerSession session;

  /// 撤销一次合并：写一条拆开证据，同一组流水的合并决定不再生效。
  Future<void> split(List<String> txnIds) async {
    final ids = _normalize(txnIds);
    await session.run((tx) async {
      tx.append(
        (id, now) => TxnMergeSplit(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnIds: ids,
        ),
      );
    });
  }

  Future<void> call(List<String> txnIds, {String? keepTxnId}) async {
    final ids = _normalize(txnIds);
    final keep = keepTxnId?.trim();
    if (keep != null && keep.isNotEmpty && !ids.contains(keep)) {
      throw ArgumentError('保留的流水必须属于合并组');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => TxnMergeConfirmed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnIds: ids,
          keepTxnId: keep == null || keep.isEmpty ? null : keep,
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
