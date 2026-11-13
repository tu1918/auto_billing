import '../model/draft.dart';
import '../model/ledger_view.dart';

/// 同一账户上同额、反向、时间接近的两条资金转移腿是一次「过路」时，
/// 把前后两个自动转账组合并成一组。合并后的组保留全部腿：过路账户上的
/// 两条仍在组内，作为路径证据；两端取首尾账户。
///
/// 手动确认、手动新增、手动标记转账产生的组，以及包含这些腿的组不参与，
/// 用户决定优先。同额候选不唯一时宁可不合并。
List<TransferGroup> mergeTransferChains({
  required List<TransferGroup> groups,
  required List<Txn> txns,
  required Set<String> protectedGroupIds,
  required Set<String> protectedTxnIds,
  required Duration window,
}) {
  final byId = {for (final txn in txns) txn.id: txn};
  var current = [...groups];
  while (true) {
    final next = _mergeOnce(
      current,
      byId,
      protectedGroupIds,
      protectedTxnIds,
      window,
    );
    if (next.length == current.length) return current;
    current = next;
  }
}

List<TransferGroup> _mergeOnce(
  List<TransferGroup> groups,
  Map<String, Txn> byId,
  Set<String> protectedGroupIds,
  Set<String> protectedTxnIds,
  Duration window,
) {
  final eligible = <TransferGroup>[];
  for (final group in groups) {
    if (protectedGroupIds.contains(group.id)) continue;
    if (group.txnIds.any(protectedTxnIds.contains)) continue;
    if (group.fromAccountId == null || group.toAccountId == null) continue;
    if (group.fromAccountId == group.toAccountId) continue;
    if (group.txnIds.any((id) => !byId.containsKey(id))) continue;
    eligible.add(group);
  }
  if (eligible.length < 2) return groups;

  final outgoing = <String, List<_Edge>>{};
  final incoming = <String, List<_Edge>>{};
  for (var i = 0; i < eligible.length; i++) {
    for (var j = i + 1; j < eligible.length; j++) {
      final edge = _match(eligible[i], eligible[j], byId, window);
      if (edge == null) continue;
      outgoing.putIfAbsent(edge.upstream.id, () => []).add(edge);
      incoming.putIfAbsent(edge.downstream.id, () => []).add(edge);
    }
  }
  if (outgoing.isEmpty) return groups;

  /// 每个组最多只能有一个上游、一个下游；同一侧出现多个候选就整条边放弃。
  final unique = <_Edge>[];
  for (final edges in outgoing.values) {
    if (edges.length != 1) continue;
    final edge = edges.single;
    if ((incoming[edge.downstream.id]?.length ?? 0) != 1) continue;
    unique.add(edge);
  }
  if (unique.isEmpty) return groups;

  final nextOf = <String, _Edge>{
    for (final edge in unique) edge.upstream.id: edge,
  };
  final hasPrevious = {for (final edge in unique) edge.downstream.id};
  final visited = <String>{};
  final consumed = <String>{};
  final merged = <TransferGroup>[];

  for (final edge in unique) {
    if (hasPrevious.contains(edge.upstream.id)) continue;
    if (visited.contains(edge.upstream.id)) continue;
    final path = <TransferGroup>[];
    String? cursor = edge.upstream.id;
    var cyclic = false;
    while (cursor != null) {
      if (!visited.add(cursor)) {
        cyclic = true;
        break;
      }
      final current = nextOf[cursor];
      if (current == null) break;
      path.add(current.upstream);
      cursor = current.downstream.id;
    }
    if (cyclic || path.isEmpty) continue;
    final lastEdge = nextOf[path.last.id];
    if (lastEdge == null) continue;
    path.add(lastEdge.downstream);
    if (path.length < 2) continue;
    final from = path.first.fromAccountId;
    final to = path.last.toAccountId;
    if (from == null || to == null || from == to) continue;
    final ids = <String>{for (final group in path) ...group.txnIds}.toList()
      ..sort();
    consumed.addAll(path.map((group) => group.id));
    merged.add(
      TransferGroup(
        id: ids.first,
        txnIds: ids,
        confidence: 1,
        fromAccountId: from,
        toAccountId: to,
      ),
    );
  }

  if (merged.isEmpty) return groups;
  return [
    for (final group in groups)
      if (!consumed.contains(group.id)) group,
    ...merged,
  ];
}

_Edge? _match(
  TransferGroup a,
  TransferGroup b,
  Map<String, Txn> byId,
  Duration window,
) {
  final forward = _edge(a, b, byId, window);
  if (forward != null) return forward;
  return _edge(b, a, byId, window);
}

_Edge? _edge(
  TransferGroup upstream,
  TransferGroup downstream,
  Map<String, Txn> byId,
  Duration window,
) {
  final from = upstream.fromAccountId;
  final middle = upstream.toAccountId;
  final to = downstream.toAccountId;
  if (from == null || middle == null || to == null) return null;
  if (downstream.fromAccountId != middle) return null;
  if (from == middle || to == middle || from == to) return null;

  final incoming = _legsOn(upstream, middle, Direction.inflow, byId);
  final outgoing = _legsOn(downstream, middle, Direction.outflow, byId);
  if (incoming.length != 1 || outgoing.length != 1) return null;

  final into = incoming.single;
  final out = outgoing.single;
  if (into.amountCents != out.amountCents) return null;
  if (into.occurredAt.difference(out.occurredAt).abs() > window) return null;
  if (!into.isEffective || !out.isEffective) return null;
  if (into.flow != FlowKind.transfer || out.flow != FlowKind.transfer) {
    return null;
  }
  return _Edge(upstream: upstream, downstream: downstream);
}

List<Txn> _legsOn(
  TransferGroup group,
  String accountId,
  Direction direction,
  Map<String, Txn> byId,
) {
  final legs = <Txn>[];
  for (final id in group.txnIds) {
    final txn = byId[id];
    if (txn == null) continue;
    if (txn.accountId != accountId) continue;
    if (txn.direction != direction) continue;
    if (txn.amountCents <= 0) continue;
    legs.add(txn);
  }
  return legs;
}

final class _Edge {
  const _Edge({required this.upstream, required this.downstream});

  final TransferGroup upstream;
  final TransferGroup downstream;
}
