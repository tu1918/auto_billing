/// 预算池调拨语义：transfer 正式转移，borrow 临时借调。
enum BudgetTransferSemantics { transfer, borrow }

/// 借调单状态：open 未处理，settled 已结清，forgiven 已豁免。
enum BudgetTransferStatus { open, settled, forgiven }

/// 一条预算池调拨的派生记录。transfer 语义没有 open 状态，
/// borrow 语义默认 open，直到结清或豁免。
final class BudgetTransferRecord {
  const BudgetTransferRecord({
    required this.id,
    required this.fromBudgetId,
    required this.toBudgetId,
    required this.amountCents,
    required this.occurredAt,
    required this.semantics,
    required this.status,
    this.note,
    this.settledAt,
    this.settledByTransferId,
    this.forgivenAt,
  });

  final String id;
  final String fromBudgetId;
  final String toBudgetId;

  /// 恒为正数；方向由 from / to 决定。
  final int amountCents;
  final DateTime occurredAt;
  final BudgetTransferSemantics semantics;
  final BudgetTransferStatus status;
  final String? note;
  final DateTime? settledAt;
  final String? settledByTransferId;
  final DateTime? forgivenAt;

  /// 源池记一笔应收额度（别人还欠我）。
  bool get isOpenBorrow =>
      semantics == BudgetTransferSemantics.borrow &&
      status == BudgetTransferStatus.open;

  BudgetTransferRecord copyWith({
    BudgetTransferStatus? status,
    DateTime? settledAt,
    String? settledByTransferId,
    DateTime? forgivenAt,
  }) => BudgetTransferRecord(
    id: id,
    fromBudgetId: fromBudgetId,
    toBudgetId: toBudgetId,
    amountCents: amountCents,
    occurredAt: occurredAt,
    semantics: semantics,
    status: status ?? this.status,
    note: note,
    settledAt: settledAt ?? this.settledAt,
    settledByTransferId: settledByTransferId ?? this.settledByTransferId,
    forgivenAt: forgivenAt ?? this.forgivenAt,
  );
}

/// 预算调拨视图：所有调拨单按发生时间排序，外加当前 open 的借调单列表。
final class BudgetTransferView {
  const BudgetTransferView({required this.at, required this.transfers});

  final DateTime? at;
  final List<BudgetTransferRecord> transfers;

  static const empty = BudgetTransferView(at: null, transfers: []);

  /// 未结清、未豁免的借调单，按发生时间正序。
  List<BudgetTransferRecord> get openBorrows =>
      transfers.where((record) => record.isOpenBorrow).toList(growable: false);

  BudgetTransferRecord? byId(String id) {
    for (final record in transfers) {
      if (record.id == id) return record;
    }
    return null;
  }
}

/// 汇总某个预算在 [start, end) 区间内从调拨中获得的净额度变化。
///
/// 统一节点的调拨单两端存的是节点 id，口径与旧预算一致。
int budgetTransferNetForPeriod({
  required BudgetTransferView transfers,
  required String planId,
  required DateTime start,
  required DateTime end,
}) {
  var net = 0;
  for (final record in transfers.transfers) {
    if (record.occurredAt.isBefore(start)) continue;
    if (!record.occurredAt.isBefore(end)) continue;
    if (record.toBudgetId == planId) net += record.amountCents;
    if (record.fromBudgetId == planId) net -= record.amountCents;
  }
  return net;
}
