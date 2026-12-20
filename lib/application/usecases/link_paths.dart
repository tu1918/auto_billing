import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 用户确认或拒绝「这几条流水属于同一次支付」。
/// 确认时按 `Txn.layer` 归位，同一层最多一条；拒绝后派生层不再自动配对。
final class LinkPathsUseCase {
  const LinkPathsUseCase({required this.session});

  final LedgerSession session;

  Future<void> confirm({required List<String> txnIds}) async {
    final txns = _resolve(txnIds);
    final byLayer = <PaymentLayer, String>{};
    for (final txn in txns) {
      final existing = byLayer[txn.layer];
      if (existing != null && existing != txn.id) {
        throw ArgumentError('同一层只能有一条流水');
      }
      byLayer[txn.layer] = txn.id;
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => PathLinked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          orderTxnId: byLayer[PaymentLayer.order],
          paymentTxnId: byLayer[PaymentLayer.payment],
          legTxnId: byLayer[PaymentLayer.leg],
        ),
      );
    });
  }

  Future<void> reject({required List<String> txnIds}) async {
    final ids = _resolve(txnIds);
    if (ids.length < 2) throw ArgumentError('至少两条流水才能判断路径');
    final sorted = [for (final txn in ids) txn.id]..sort();

    await session.run((tx) async {
      tx.append(
        (id, now) => PathRejected(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnIds: sorted,
        ),
      );
    });
  }

  List<Txn> _resolve(List<String> txnIds) {
    final ids = {for (final id in txnIds) id.trim()}
      ..removeWhere((id) => id.isEmpty);
    if (ids.isEmpty) throw ArgumentError('至少选择一条流水');

    final byId = {for (final txn in session.view.txnsOf()) txn.id: txn};
    final missing = ids.where((id) => !byId.containsKey(id)).toList();
    if (missing.isNotEmpty) {
      throw ArgumentError('流水不存在：${missing.first}');
    }
    return [for (final id in ids) byId[id]!];
  }
}
