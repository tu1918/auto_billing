import 'dart:math' as math;

import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_funding.dart';
import '../../domain/plan_budget_rules.dart';
import '../session/ledger_session.dart';

final class PlanProgress {
  const PlanProgress({
    required this.nodeId,
    required this.throughDay,
    required this.plannedCents,
    required this.actualCents,
    required this.direction,
  });

  final String nodeId;
  final DateTime throughDay;
  final int plannedCents;
  final int actualCents;
  final PlanBudgetDirection direction;

  int get remainingCents => math.max(0, plannedCents - actualCents);
  int get overageCents => math.max(0, actualCents - plannedCents);
  bool get isIncome => direction == PlanBudgetDirection.inflow;
}

final class DailyPlanActual {
  const DailyPlanActual({
    required this.day,
    required this.plannedCents,
    required this.actualCents,
    required this.cumulativePlannedCents,
    required this.cumulativeActualCents,
  });

  final DateTime day;
  final int plannedCents;
  final int actualCents;
  final int cumulativePlannedCents;
  final int cumulativeActualCents;
}

final class PlanFundingGap {
  const PlanFundingGap({
    required this.need,
    required this.paidCents,
    required this.reservedCents,
    required this.conditionalIncomeCents,
    required this.confirmedGapCents,
    required this.unbackedGapCents,
  });

  final PlanFundingNeed need;
  final int paidCents;
  final int reservedCents;
  final int conditionalIncomeCents;
  final int confirmedGapCents;
  final int unbackedGapCents;
}

final class AccountBalanceProjection {
  const AccountBalanceProjection({
    required this.accountId,
    required this.throughDay,
    required this.expectedBalanceCents,
    required this.reservedCents,
    required this.availableBalanceCents,
  });

  final String accountId;
  final DateTime throughDay;
  final int expectedBalanceCents;
  final int reservedCents;
  final int availableBalanceCents;
}

final class AllocationImpact {
  const AllocationImpact({
    required this.parentId,
    required this.changedChildIds,
    required this.affectedDescendantIds,
    required this.availableBeforeCents,
    required this.availableAfterCents,
    required this.issues,
  });

  final String parentId;
  final List<String> changedChildIds;
  final List<String> affectedDescendantIds;
  final int availableBeforeCents;
  final int availableAfterCents;
  final List<PlanBudgetIssue> issues;

  bool get isValid => issues.isEmpty;
}

final class PlanQueries {
  const PlanQueries({required this.session});

  final LedgerSession session;

  PlanProgress progressOf(String nodeId, DateTime throughDay) {
    final node = session.planBudgetView.byId(nodeId);
    if (node == null) throw ArgumentError.value(nodeId, 'nodeId', '计划预算不存在');
    final end = _day(throughDay);
    var planned = 0;
    final first = planBudgetDay(node.period.start);
    if (!end.isBefore(first)) {
      var day = first;
      while (!day.isAfter(end)) {
        planned += session.planBudgetDay(day).amountOf(nodeId);
        day = DateTime(day.year, day.month, day.day + 1);
      }
    }
    final received = session.projectionQueries.effectiveReceivedCentsOf(nodeId);
    final paid = session.projectionQueries.effectivePaidCentsOf(nodeId);
    if (node.direction == PlanBudgetDirection.outflow) {
      planned += received;
    }
    return PlanProgress(
      nodeId: nodeId,
      throughDay: end,
      plannedCents: planned,
      actualCents: node.direction == PlanBudgetDirection.inflow
          ? received - paid
          : paid,
      direction: node.direction,
    );
  }

  List<DailyPlanActual> dailyAndCumulative(
    String nodeId,
    DateTime from,
    DateTime to,
  ) {
    final start = _day(from);
    final end = _day(to);
    if (end.isBefore(start)) throw ArgumentError('结束日期不能早于开始日期');
    final node = session.planBudgetView.byId(nodeId);
    if (node == null) throw ArgumentError.value(nodeId, 'nodeId', '计划预算不存在');
    final actualByDay = <DateTime, int>{};
    final plannedByDay = <DateTime, int>{};
    DateTime clampDay(DateTime value) {
      final day = _day(value);
      if (day.isBefore(start)) return start;
      if (day.isAfter(end)) return end;
      return day;
    }

    for (final settlement in session.planFunding.settlementsOf(nodeId)) {
      final day = clampDay(settlement.occurredOn);
      final income = settlement.kind == PlanSettlementKind.incomeReceived;
      if (node.direction == PlanBudgetDirection.outflow && income) {
        plannedByDay.update(
          day,
          (value) => value + settlement.amountCents,
          ifAbsent: () => settlement.amountCents,
        );
        continue;
      }
      final delta = node.direction == PlanBudgetDirection.inflow && !income
          ? -settlement.amountCents
          : settlement.amountCents;
      actualByDay.update(day, (value) => value + delta, ifAbsent: () => delta);
    }
    final result = <DailyPlanActual>[];
    var cumulativePlanned = 0;
    var cumulativeActual = 0;
    var day = start;
    while (!day.isAfter(end)) {
      final planned =
          session.planBudgetDay(day).amountOf(nodeId) +
          (plannedByDay[day] ?? 0);
      final actual = actualByDay[day] ?? 0;
      cumulativePlanned += planned;
      cumulativeActual += actual;
      result.add(
        DailyPlanActual(
          day: day,
          plannedCents: planned,
          actualCents: actual,
          cumulativePlannedCents: cumulativePlanned,
          cumulativeActualCents: cumulativeActual,
        ),
      );
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return result;
  }

  List<PlanFundingGap> uncoveredFunding(DateTime throughDay) {
    final end = _day(throughDay);
    final result = <PlanFundingGap>[];
    for (final need in session.planFunding.needs) {
      if (need.dueOn.isAfter(end)) continue;
      final progress = session.planFunding.progressOf(need.id);
      if (progress.confirmedGapCents == 0 && progress.unbackedGapCents == 0) {
        continue;
      }
      result.add(
        PlanFundingGap(
          need: need,
          paidCents: progress.paidCents,
          reservedCents: progress.reservedCents,
          conditionalIncomeCents: progress.conditionalIncomeCents,
          confirmedGapCents: progress.confirmedGapCents,
          unbackedGapCents: progress.unbackedGapCents,
        ),
      );
    }
    result.sort((left, right) => left.need.dueOn.compareTo(right.need.dueOn));
    return result;
  }

  AccountBalanceProjection projectAccount(
    String accountId,
    DateTime throughDay,
  ) {
    final end = _day(throughDay);
    Account? account;
    for (final value in session.view.accounts) {
      if (value.id == accountId) account = value;
    }
    if (account == null) {
      throw ArgumentError.value(accountId, 'accountId', '账户不存在');
    }
    var balance = account.openingBalanceCents;
    for (final txn in session.view.txnsOf()) {
      if (txn.accountId != accountId ||
          !txn.affectsBalance ||
          txn.isClosed ||
          txn.isAccountUnread) {
        continue;
      }
      if (account.openingBalanceAt != null &&
          !txn.occurredAt.isAfter(account.openingBalanceAt!)) {
        continue;
      }
      final occurred = _day(txn.occurredAt);
      if (occurred.isAfter(end)) continue;
      balance += txn.direction == Direction.inflow
          ? txn.amountCents
          : -txn.amountCents;
    }
    final reserved = session.planFunding.reservedFromAccount(accountId);
    return AccountBalanceProjection(
      accountId: accountId,
      throughDay: end,
      expectedBalanceCents: balance,
      reservedCents: reserved,
      availableBalanceCents: math.max(0, balance - reserved),
    );
  }

  AllocationImpact previewAllocation(RebalancePlanBudget command) {
    final view = session.planBudgetView;
    final parent = view.byId(command.parentId);
    if (parent == null) {
      return AllocationImpact(
        parentId: command.parentId,
        changedChildIds: const [],
        affectedDescendantIds: const [],
        availableBeforeCents: 0,
        availableAfterCents: 0,
        issues: const [
          PlanBudgetIssue(
            nodeId: '',
            kind: PlanBudgetIssueKind.missingParent,
            message: '父计划不存在',
          ),
        ],
      );
    }
    final replacements = <PlanBudgetNode>[];
    final changed = <String>[];
    final inputIssues = <PlanBudgetIssue>[];
    for (final change in command.children) {
      final child = view.byId(change.childId);
      if (child == null || child.parentId != parent.id) {
        inputIssues.add(
          PlanBudgetIssue(
            nodeId: change.childId,
            kind: PlanBudgetIssueKind.invalidCommand,
            message: '只能调整父节点的直接子项',
          ),
        );
        continue;
      }
      final nextOwn = change.ownAmountCents ?? view.ownAmountAt(child.id);
      final nextProjection = change.changesProjection
          ? change.projection
          : child.projection;
      replacements.add(
        PlanBudgetNode(
          id: child.id,
          parentId: child.parentId,
          title: child.title,
          direction: child.direction,
          amountCents: change.amountCents,
          ownAmountCents: nextOwn,
          period: child.period,
          projection: nextProjection,
        ),
      );
      changed.add(child.id);
    }
    final nodes = {for (final node in view.nodes) node.id: node};
    for (final replacement in replacements) {
      nodes[replacement.id] = replacement;
    }
    final candidate = PlanBudgetView(nodes: nodes.values.toList());
    final descendants = <String>{};
    for (final childId in changed) {
      final pending = [...candidate.childrenOf(childId)];
      while (pending.isNotEmpty) {
        final node = pending.removeLast();
        if (descendants.add(node.id)) {
          pending.addAll(candidate.childrenOf(node.id));
        }
      }
    }
    final issues = [
      ...inputIssues,
      ...diagnosePlanBudget(candidate),
      if (command.children.isEmpty)
        PlanBudgetIssue(
          nodeId: parent.id,
          kind: PlanBudgetIssueKind.invalidCommand,
          message: '重分配至少需要一个直接子项',
        ),
    ];
    return AllocationImpact(
      parentId: parent.id,
      changedChildIds: List.unmodifiable(changed),
      affectedDescendantIds: List.unmodifiable(descendants),
      availableBeforeCents: view.availableAt(parent.id),
      availableAfterCents:
          diagnosePlanBudget(candidate)
              .any((issue) => issue.nodeId == parent.id)
          ? view.availableAt(parent.id)
          : candidate.availableAt(parent.id),
      issues: issues,
    );
  }

  DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
}
