import '../derivation_config.dart';
import '../model/draft.dart';
import '../model/ledger_view.dart';
import '../model/op.dart';
import '../model/payment_path.dart';

/// 把订单（L0）、支付单（L1）、资金腿（L2）按金额、时间窗与强键连成路径。
///
/// 匹配规则是保守的：
/// - 强键（资金腿/支付单记着上家的交易号）不受时间窗限制；
/// - 每条上家最多配一条下家，每条下家最多配一条上家；
/// - 一条下家被多条上家同时认领时不替用户选，产出 `pathCandidate` 待确认；
/// - 一条上家有多条下家时只取时间最近的一条，其余下家单独成路径。
PathMatchResult matchPaths(
  List<Txn> txns,
  DerivationConfig config, {
  Set<String> rejectedTxnIds = const {},
  List<PathLinked> confirmedPaths = const [],
}) {
  final reserved = <String>{
    for (final linked in confirmedPaths) ...[
      if (linked.orderTxnId != null) linked.orderTxnId!,
      if (linked.paymentTxnId != null) linked.paymentTxnId!,
      if (linked.legTxnId != null) linked.legTxnId!,
    ],
  };
  final orders = _sortByTime(
    txns.where((txn) => txn.layer == PaymentLayer.order),
  );
  final payments = _sortByTime(
    txns.where((txn) => txn.layer == PaymentLayer.payment),
  );
  final legs = _sortByTime(txns.where((txn) => txn.layer == PaymentLayer.leg));

  final orderPayment = _matchLayer(
    orders,
    payments,
    config,
    reserved: reserved,
    rejectedTxnIds: rejectedTxnIds,
  );
  final paymentLeg = _matchLayer(
    payments,
    legs,
    config,
    reserved: reserved,
    rejectedTxnIds: rejectedTxnIds,
  );

  final byId = {for (final txn in txns) txn.id: txn};
  final paths = <PaymentPath>[];
  final coveredPayments = <String>{};
  final coveredLegs = <String>{};

  for (final order in orders) {
    if (reserved.contains(order.id)) continue;
    final paymentId = orderPayment.matches[order.id];
    final legId = paymentId == null ? null : paymentLeg.matches[paymentId];
    if (paymentId != null) coveredPayments.add(paymentId);
    if (legId != null) coveredLegs.add(legId);
    final layers = 1 + (paymentId == null ? 0 : 1) + (legId == null ? 0 : 1);
    paths.add(
      PaymentPath(
        id: 'path:${order.id}',
        orderTxnId: order.id,
        paymentTxnId: paymentId,
        legTxnId: legId,
        state: paymentId == null
            ? PathState.missingPayment
            : legId == null
            ? PathState.missingLeg
            : PathState.complete,
        confidence: layers / 3,
      ),
    );
  }

  for (final payment in payments) {
    if (reserved.contains(payment.id)) continue;
    if (coveredPayments.contains(payment.id)) continue;
    final legId = paymentLeg.matches[payment.id];
    if (legId != null) coveredLegs.add(legId);
    paths.add(
      PaymentPath(
        id: 'path:${payment.id}',
        paymentTxnId: payment.id,
        legTxnId: legId,
        state: PathState.missingOrder,
        confidence: (legId == null ? 1 : 2) / 3,
      ),
    );
  }

  for (final leg in legs) {
    if (reserved.contains(leg.id)) continue;
    if (coveredLegs.contains(leg.id)) continue;
    paths.add(
      PaymentPath(
        id: 'path:${leg.id}',
        legTxnId: leg.id,
        state: PathState.missingPayment,
        confidence: 1 / 3,
      ),
    );
  }

  for (final linked in confirmedPaths) {
    final hasOrder = linked.orderTxnId != null;
    final hasPayment = linked.paymentTxnId != null;
    final hasLeg = linked.legTxnId != null;
    if (!hasOrder && !hasPayment && !hasLeg) continue;
    final root = linked.orderTxnId ?? linked.paymentTxnId ?? linked.legTxnId!;
    paths.add(
      PaymentPath(
        id: 'path:$root',
        orderTxnId: linked.orderTxnId,
        paymentTxnId: linked.paymentTxnId,
        legTxnId: linked.legTxnId,
        state: !hasPayment
            ? PathState.missingPayment
            : !hasLeg
            ? PathState.missingLeg
            : !hasOrder
            ? PathState.missingOrder
            : PathState.complete,
        confidence: 1.0,
      ),
    );
  }

  paths.sort((a, b) {
    final at = _rootTime(a, byId);
    final bt = _rootTime(b, byId);
    final byTime = at.compareTo(bt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  return PathMatchResult(
    paths: paths,
    pending: [...orderPayment.pending, ...paymentLeg.pending],
  );
}

DateTime _rootTime(PaymentPath path, Map<String, Txn> byId) {
  for (final id in path.txnIds) {
    final txn = byId[id];
    if (txn != null) return txn.effectiveMatchTime;
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}

final class PathMatchResult {
  const PathMatchResult({required this.paths, required this.pending});

  final List<PaymentPath> paths;
  final List<PendingItem> pending;
}

List<Txn> _sortByTime(Iterable<Txn> txns) => txns.toList()
  ..sort((a, b) {
    final byTime = a.effectiveMatchTime.compareTo(b.effectiveMatchTime);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

final class _LayerMatch {
  _LayerMatch(this.matches, this.pending);

  /// 上家 id → 下家 id。
  final Map<String, String> matches;
  final List<PendingItem> pending;
}

_LayerMatch _matchLayer(
  List<Txn> uppers,
  List<Txn> lowers,
  DerivationConfig config, {
  Set<String> reserved = const {},
  Set<String> rejectedTxnIds = const {},
}) {
  final candidates = <String, List<Txn>>{};
  for (final upper in uppers) {
    if (reserved.contains(upper.id)) continue;
    final weak = lowers
        .where(
          (lower) =>
              !reserved.contains(lower.id) &&
              !(rejectedTxnIds.contains(upper.id) &&
                  rejectedTxnIds.contains(lower.id)) &&
              upper.amountCents == lower.amountCents &&
              upper.direction == lower.direction &&
              upper.effectiveMatchTime
                      .difference(lower.effectiveMatchTime)
                      .abs() <=
                  config.mergeWindow,
        )
        .toList();
    final strong = lowers
        .where(
          (lower) =>
              !reserved.contains(lower.id) &&
              !(rejectedTxnIds.contains(upper.id) &&
                  rejectedTxnIds.contains(lower.id)) &&
              _strongKey(upper, lower),
        )
        .toList();
    final list = strong.isNotEmpty ? strong : weak;
    if (list.isNotEmpty) candidates[upper.id] = list;
  }

  final matches = <String, String>{};
  final usedLower = <String>{};

  void assign(String upperId, String lowerId) {
    matches[upperId] = lowerId;
    usedLower.add(lowerId);
  }

  // 强键唯一时直接确定。
  for (final upper in uppers) {
    final strong = candidates[upper.id]
        ?.where((lower) => _strongKey(upper, lower))
        .toList();
    if (strong != null && strong.length == 1) {
      final lower = strong.single;
      if (!usedLower.contains(lower.id)) assign(upper.id, lower.id);
    }
  }

  // 互相唯一的候选：上家只认这一条、这条也只被它认领。
  for (final upper in uppers) {
    if (matches.containsKey(upper.id)) continue;
    final available = candidates[upper.id]
        ?.where((lower) => !usedLower.contains(lower.id))
        .toList();
    if (available == null || available.length != 1) continue;
    final lower = available.single;
    final claimants = uppers.where(
      (other) =>
          !matches.containsKey(other.id) &&
          candidates[other.id]?.any((item) => item.id == lower.id) == true,
    );
    if (claimants.length == 1) assign(upper.id, lower.id);
  }

  // 上家有多条下家、但下家只被它认领：取时间最近的一条，其余单独成路径。
  for (final lower in lowers) {
    if (usedLower.contains(lower.id)) continue;
    final claimants = uppers
        .where(
          (upper) =>
              !matches.containsKey(upper.id) &&
              candidates[upper.id]?.any((item) => item.id == lower.id) == true,
        )
        .toList();
    if (claimants.length != 1) continue;
    assign(claimants.single.id, lower.id);
  }

  // 一条下家被多条上家认领：不替用户选，交给路径候选。
  final pending = <PendingItem>[];
  for (final lower in lowers) {
    if (usedLower.contains(lower.id)) continue;
    final claimants = uppers
        .where(
          (upper) =>
              !matches.containsKey(upper.id) &&
              candidates[upper.id]?.any((item) => item.id == lower.id) == true,
        )
        .toList();
    if (claimants.length < 2) continue;
    pending.add(
      PendingItem(
        kind: PendingKind.pathCandidate,
        txnId: lower.id,
        message: '有 ${claimants.length} 条流水可能属于同一次支付，需要确认路径',
        candidatePaths: [
          for (final upper in claimants) [upper.id, lower.id],
        ],
      ),
    );
  }

  return _LayerMatch(matches, pending);
}

bool _strongKey(Txn upper, Txn lower) {
  final externalId = upper.externalId;
  final parentId = lower.parentExternalId;
  return externalId != null &&
      externalId.isNotEmpty &&
      parentId != null &&
      parentId.isNotEmpty &&
      externalId == parentId;
}
