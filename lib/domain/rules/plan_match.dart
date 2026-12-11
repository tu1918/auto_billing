import 'dart:math' as math;

import '../model/draft.dart';
import '../model/ledger_view.dart';
import '../model/planning.dart';

final class SettlementCandidate {
  const SettlementCandidate({
    required this.txn,
    required this.sameAccount,
    required this.sameAmount,
    required this.dayDistance,
  });

  final Txn txn;
  final bool sameAccount;
  final bool sameAmount;
  final int dayDistance;
}

/// 按类型筛候选：
/// - 收支 / 归还：出账或入账流水，期次指定了账户时账户要一致；
/// - 转移：转账组，转出腿在转出账户上，组的另一端是转入账户。
/// 日期范围是「首日前 3 天到末日后 3 天」，金额容差不变。
/// 候选只建议，不自动应用。
List<SettlementCandidate> settlementCandidates({
  required FutureFlow flow,
  required Iterable<Txn> txns,
  required List<TransferGroup> groups,
}) {
  final firstDay = flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
  if (firstDay == null) return const [];
  final first = DateTime(firstDay.year, firstDay.month, firstDay.day);
  // 窗口的 to 是末日后一天 0 点（左闭右开），退一天是末日。
  final lastRaw = flow.spec.expectedWindow?.to.subtract(const Duration(days: 1));
  final last = lastRaw == null || lastRaw.isBefore(first)
      ? first
      : DateTime(lastRaw.year, lastRaw.month, lastRaw.day);
  final rangeStart = first.subtract(const Duration(days: 3));
  final rangeEnd = last.add(const Duration(days: 3));

  final spec = flow.spec;
  final expectedCents = spec.amount.expectedCents;
  final tolerance = math.max(10000, expectedCents * 5 ~/ 100);
  // 挂欠条的分期补回看转入腿（钱回到欠条待收回的一侧），
  // 普通转移看转出腿。
  final Direction? expectedDirection = switch (spec.kind) {
    PlanKind.expense || PlanKind.payable => Direction.outflow,
    PlanKind.income || PlanKind.receivable => Direction.inflow,
    PlanKind.transfer => spec.advanceId != null
        ? Direction.inflow
        : Direction.outflow,
  };
  final groupByTxnId = {
    for (final group in groups)
      for (final txnId in group.txnIds) txnId: group,
  };
  final candidates = <SettlementCandidate>[];

  for (final txn in txns) {
    if (!txn.isEffective || txn.direction != expectedDirection) continue;
    switch (spec.kind) {
      case PlanKind.transfer:
        final group = groupByTxnId[txn.id];
        if (group == null) continue;
        if (group.fromAccountId != spec.fromAccountId ||
            group.toAccountId != spec.toAccountId) {
          continue;
        }
        // 分期补回的入账腿要落在转入账户上。
        if (spec.advanceId != null && txn.accountId != spec.toAccountId) {
          continue;
        }
      case PlanKind.expense ||
          PlanKind.payable ||
          PlanKind.income ||
          PlanKind.receivable:
        if (spec.accountId != null && spec.accountId != txn.accountId) continue;
    }
    final txnDay = DateTime(
      txn.occurredAt.year,
      txn.occurredAt.month,
      txn.occurredAt.day,
    );
    if (txnDay.isBefore(rangeStart) || txnDay.isAfter(rangeEnd)) continue;
    final dayDistance = _rangeDayDistance(txnDay, first, last);
    final difference = (txn.amountCents - expectedCents).abs();
    if (difference > tolerance) continue;
    candidates.add(
      SettlementCandidate(
        txn: txn,
        sameAccount: spec.accountId == null || spec.accountId == txn.accountId,
        sameAmount: difference == 0,
        dayDistance: dayDistance,
      ),
    );
  }

  candidates.sort((a, b) {
    if (a.sameAmount != b.sameAmount) return a.sameAmount ? -1 : 1;
    final aRelated = _related(flow, a.txn);
    final bRelated = _related(flow, b.txn);
    if (aRelated != bRelated) return aRelated ? -1 : 1;
    final byDistance = a.dayDistance.compareTo(b.dayDistance);
    if (byDistance != 0) return byDistance;
    final byTime = a.txn.occurredAt.compareTo(b.txn.occurredAt);
    return byTime != 0 ? byTime : a.txn.id.compareTo(b.txn.id);
  });
  return List.unmodifiable(candidates);
}

/// 流水日期到期次范围的距离：落在范围内是 0，外面算到最近一端。
int _rangeDayDistance(DateTime txnDay, DateTime first, DateTime last) {
  if (txnDay.isBefore(first)) return first.difference(txnDay).inDays;
  if (txnDay.isAfter(last)) return txnDay.difference(last).inDays;
  return 0;
}

bool _related(FutureFlow flow, Txn txn) {
  final planText = '${flow.spec.title} ${flow.spec.counterparty}'.trim();
  final txnTitle = txn.displayTitle.trim();
  final txnText = '$txnTitle ${txn.description} ${txn.counterparty}'.trim();
  if (planText.isEmpty || txnText.isEmpty) return false;
  return (txnTitle.isNotEmpty && planText.contains(txnTitle)) ||
      txnText.contains(flow.spec.title) ||
      (flow.spec.counterparty.isNotEmpty &&
          txnText.contains(flow.spec.counterparty));
}
