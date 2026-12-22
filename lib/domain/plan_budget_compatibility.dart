import 'model/budget.dart';
import 'model/budget_transfer.dart';
import 'advance_budget_occupation.dart';
import 'model/budget_view.dart';
import 'model/ledger_view.dart';
import 'model/plan_budget.dart';
import 'model/plan_funding.dart';
import 'model/plan_recurrence.dart';
import 'model/plan_semantics.dart';
import 'model/planning.dart';
import 'derive_plan_funding.dart';

/// 旧预算页面读取统一计划预算时的兼容视图。
///
/// 这里只把已经存在的统一事实投影成旧卡片所需字段，不复制写模型。旧预算
/// 与新根节点分别保留来源 ID；同 ID 已经由迁移记录呈现时不会重复加入。
BudgetView compatibleBudgetView({
  required BudgetView legacy,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanFundingView funding,
  required DateTime from,
  required DateTime to,
  required DateTime now,
  Set<String> migratedBudgetSourceIds = const {},
  Set<String> closedNodeIds = const {},
  PlanRecurrenceView? recurrence,
  BudgetTransferView? transfers,
  List<Borrow> borrows = const [],
}) {
  final start = _day(from);
  final endExclusive = _day(to);
  final today = _day(now);
  final knownIds = {for (final envelope in legacy.envelopes) envelope.planId};
  final envelopes = [
    for (final envelope in legacy.envelopes)
      if (!migratedBudgetSourceIds.contains(envelope.planId)) envelope,
  ];
  for (final node in tree.nodes) {
    if (node.parentId != null ||
        knownIds.contains(node.id) ||
        closedNodeIds.contains(node.id)) {
      continue;
    }
    final policy = semantics.of(node.id);
    // 预算卡只展示日常预算。目标与收支计划由计划列表和收支日历读取，
    // 不能再因为兼容映射而同时出现在预算里。
    if ((policy?.usage ?? PlanUsage.budget) != PlanUsage.budget) {
      continue;
    }
    final periodEnd = node.period.end;
    final nodeEndExclusive = periodEnd == null
        ? null
        : DateTime(periodEnd.year, periodEnd.month, periodEnd.day + 1);
    if ((nodeEndExclusive != null && !nodeEndExclusive.isAfter(start)) ||
        node.period.start.isAfter(endExclusive)) {
      continue;
    }
    final direction = node.direction == PlanBudgetDirection.inflow
        ? PlanDirection.inflow
        : PlanDirection.outflow;
    final subtreeIds = <String>{};
    void collect(PlanBudgetNode current) {
      subtreeIds.add(current.id);
      for (final child in tree.childrenOf(current.id)) {
        collect(child);
      }
    }

    collect(node);
    final settlements = funding.settlementsOf(node.id);
    final received = settlements
        .where(
          (settlement) => settlement.kind == PlanSettlementKind.incomeReceived,
        )
        .fold(0, (sum, settlement) => sum + settlement.amountCents);
    final paid = settlements
        .where(
          (settlement) => settlement.kind == PlanSettlementKind.expensePaid,
        )
        .fold(0, (sum, settlement) => sum + settlement.amountCents);
    // 收入计划下的支出会占用目标，支出计划下的收入会扩充额度。
    final actual = direction == PlanDirection.inflow ? received - paid : paid;
    final todaySettlements = settlements.where(
      (settlement) => settlement.occurredOn == today,
    );
    final receivedToday = todaySettlements
        .where(
          (settlement) => settlement.kind == PlanSettlementKind.incomeReceived,
        )
        .fold(0, (sum, settlement) => sum + settlement.amountCents);
    final paidToday = todaySettlements
        .where(
          (settlement) => settlement.kind == PlanSettlementKind.expensePaid,
        )
        .fold(0, (sum, settlement) => sum + settlement.amountCents);
    final todayActual = direction == PlanDirection.inflow
        ? receivedToday - paidToday
        : paidToday;
    var committed = 0;
    var forecast = 0;
    for (final descendantId in subtreeIds) {
      if (descendantId == node.id || closedNodeIds.contains(descendantId)) {
        continue;
      }
      final descendant = tree.byId(descendantId);
      final childPolicy = semantics.of(descendantId);
      // 明细与子计划都算承诺 / 预计；子计划只算自己负责的额度，额度已经落到
      // 明细上的部分由明细自己算，父子不会重复。
      if (descendant == null ||
          childPolicy == null ||
          (childPolicy.usage != PlanUsage.detail &&
              childPolicy.usage != PlanUsage.subPlan)) {
        continue;
      }
      final left = _remainingForNode(
        funding,
        descendant,
        tree.ownAmountAt(descendantId),
      );
      if (left <= 0) continue;
      if (childPolicy.commitment == CommitmentKind.committed) {
        committed += left;
      } else {
        forecast += left;
      }
    }
    // 没有结束日的长期计划没有「剩余天数」；日均由开关和结束日一起决定，
    // 缺结束日时在组装信封时关掉，不在这里硬算。
    final remaining = periodEnd == null || today.isAfter(periodEnd)
        ? 1
        : periodEnd.difference(today).inDays + 1;
    final categoryId = policy?.categoryId;
    final rolloverPolicy = policy?.rolloverPolicy ?? BudgetRolloverPolicy.none;
    final carried =
        recurrence == null || rolloverPolicy == BudgetRolloverPolicy.none
        ? 0
        : _carriedFromPriorPeriods(
            node: node,
            policy: rolloverPolicy,
            recurrence: recurrence,
            tree: tree,
            funding: funding,
          );
    final transferNet = transfers == null
        ? 0
        : budgetTransferNetForPeriod(
            transfers: transfers,
            planId: node.id,
            start: node.period.start,
            end: nodeEndExclusive ?? endExclusive,
          );
    // 长期计划没有结束日，算不出「剩余天数」，所以日均只是开关打开还不够。
    final dailyPacingEnabled =
        (policy?.dailyPacingEnabled ?? true) && periodEnd != null;
    final occupations = advanceOccupationsIn(
      borrows: borrows,
      planId: node.id,
      start: node.period.start,
      endExclusive: nodeEndExclusive ?? endExclusive,
    );
    envelopes.add(
      BudgetEnvelope(
        planId: node.id,
        period: _legacyPeriod(node.period),
        periodStart: node.period.start,
        periodEnd: nodeEndExclusive ?? endExclusive,
        openEnded: periodEnd == null,
        direction: direction,
        scope: categoryId == null ? BudgetScope.total : BudgetScope.category,
        categoryId: categoryId,
        allocatedCents:
            node.amountCents +
            transferNet +
            (direction == PlanDirection.outflow ? received : 0),
        carriedCents: carried,
        actualCents: actual,
        committedCents: committed,
        forecastCents: forecast,
        rolloverPolicy: policy?.rolloverPolicy ?? BudgetRolloverPolicy.none,
        dailyPacingEnabled: dailyPacingEnabled,
        dailyPaceCents: policy?.dailyPaceCents,
        daysRemaining: remaining < 1 ? 1 : remaining,
        todayActualCents: todayActual,
        advanceOccupiedCents: occupiedCentsOf(occupations),
        advanceOccupations: List.unmodifiable(occupations),
      ),
    );
  }
  return BudgetView(at: legacy.at, envelopes: envelopes);
}

/// 逐期回溯同一生成规则下更早的期次，把剩余额度累加到 [node] 所在期次。
///
/// 口径沿用旧预算引擎：
/// - 每期剩余 = 该期额度 − 该期已结算；
/// - 超支只在 [BudgetRolloverPolicy.carryBoth] 下扣减，否则不吞后面期次的额度；
/// - 规则停用之后的期次不再产出结转；
/// - 手工建的预算节点没有前序期次，结转为 0。
int _carriedFromPriorPeriods({
  required PlanBudgetNode node,
  required BudgetRolloverPolicy policy,
  required PlanRecurrenceView recurrence,
  required PlanBudgetView tree,
  required PlanFundingView funding,
}) {
  final ruleId = _ruleOf(recurrence, node.id);
  if (ruleId == null) return 0;
  var carry = 0;
  for (final occurrence in recurrence.occurrencesOf(ruleId)) {
    if (!occurrence.period.start.isBefore(node.period.start)) continue;
    if (recurrence.isStoppedOn(ruleId, occurrence.period.start)) continue;
    final prior = tree.byId(occurrence.nodeId);
    if (prior == null) continue;
    final leftover = _remainingForNode(
      funding,
      prior,
      tree.ownAmountAt(prior.id),
    );
    if (policy == BudgetRolloverPolicy.carryBoth || leftover > 0) {
      carry += leftover;
    }
  }
  return carry;
}

/// 物化出这个节点的生成规则；手工建的节点没有规则。
String? _ruleOf(PlanRecurrenceView recurrence, String nodeId) {
  for (final entry in recurrence.occurrences.entries) {
    for (final occurrence in entry.value) {
      if (occurrence.nodeId == nodeId) return entry.key;
    }
  }
  return null;
}

/// 节点当前真正剩下或仍需补齐的额度。
///
/// [ownAmountCents] 是节点自己负责的部分：明细是整笔金额，子计划只算自己
/// 留下的部分，其余由它的明细分别承担。
int _remainingForNode(
  PlanFundingView funding,
  PlanBudgetNode node,
  int ownAmountCents,
) {
  final net = funding.netSettledByNode(node.id);
  return node.direction == PlanBudgetDirection.inflow
      ? ownAmountCents - net
      : ownAmountCents + net;
}

BudgetPeriodUnit _legacyPeriod(PlanBudgetPeriod period) {
  final end = period.end;
  if (end == null) return BudgetPeriodUnit.day;
  if (period.start == end) return BudgetPeriodUnit.day;
  if (period.start.day == 1 &&
      end.year == period.start.year &&
      end.month == period.start.month &&
      DateTime(end.year, end.month + 1, 0).day == end.day) {
    return BudgetPeriodUnit.month;
  }
  return BudgetPeriodUnit.week;
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
