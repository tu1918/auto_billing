import 'model/budget.dart';
import 'model/budget_view.dart';
import 'model/category.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';

const _budgetOpenFlowStates = {
  FutureFlowState.planned,
  FutureFlowState.due,

  /// 到了该确认的时候：按设计，逾期的期次在结清、跳过、取消之前仍进预测。
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

BudgetView deriveBudgetView({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime at,
}) {
  final plans = _plansOf(evidence);
  final envelopes = <BudgetEnvelope>[];
  final normalizedAt = DateTime(at.year, at.month, at.day);

  for (final plan in plans) {
    final anchor = budgetPlanAnchor(plan.period, plan.anchorDate);
    if (normalizedAt.isBefore(anchor)) continue;
    final stop = plan.stoppedFrom;
    if (stop != null && !at.isBefore(stop)) continue;

    final version = plan.versionAt(at);
    final endDate = version.endDate;
    if (endDate != null && !at.isBefore(endDate)) continue;
    final period = budgetPeriodContaining(plan.anchorDate, plan.period, at);
    var actual = 0;
    for (final txn in ledger.txns) {
      if (!period.contains(txn.occurredAt)) continue;
      if (!_matchesCategory(
        tree: ledger.categories,
        actualId: txn.categoryId,
        budgetId: version.categoryId,
        scope: version.scope,
      )) {
        continue;
      }
      final effect = version.direction == PlanDirection.inflow
          ? txn.effects.economicIncomeCents
          : txn.effects.economicExpenseCents;
      if (effect > 0) actual += effect;
    }

    var committed = 0;
    var forecast = 0;
    for (final flow in planning.flows) {
      if (!_budgetOpenFlowStates.contains(flow.state)) continue;
      if (flow.spec.direction != version.direction) continue;
      if (!_matchesCategory(
        tree: ledger.categories,
        actualId: flow.spec.categoryId,
        budgetId: version.categoryId,
        scope: version.scope,
      )) {
        continue;
      }
      final scheduledAt =
          flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
      if (scheduledAt == null || !period.contains(scheduledAt)) continue;
      final remaining = flow.spec.amount.expectedCents - flow.settledCents;
      if (remaining <= 0) continue;
      if (flow.spec.commitment == CommitmentKind.committed) {
        committed += remaining;
      } else {
        forecast += remaining;
      }
    }

    envelopes.add(
      BudgetEnvelope(
        planId: plan.id,
        period: plan.period,
        periodStart: period.start,
        periodEnd: period.end,
        direction: version.direction,
        scope: version.scope,
        categoryId: version.categoryId,
        allocatedCents: version.allocatedCents,
        actualCents: actual,
        committedCents: committed,
        forecastCents: forecast,
        rolloverPolicy: version.rolloverPolicy,
      ),
    );
  }

  envelopes.sort((a, b) {
    final byDirection = a.direction.index.compareTo(b.direction.index);
    if (byDirection != 0) return byDirection;
    final byScope = a.scope.index.compareTo(b.scope.index);
    if (byScope != 0) return byScope;
    return a.planId.compareTo(b.planId);
  });
  return BudgetView(at: at, envelopes: List.unmodifiable(envelopes));
}

bool _matchesCategory({
  required CategoryTree tree,
  required String? actualId,
  required String? budgetId,
  required BudgetScope scope,
}) {
  if (scope == BudgetScope.total) return true;
  if (actualId == null || budgetId == null) return false;
  var current = tree.byId(actualId);
  final seen = <String>{};
  while (current != null && seen.add(current.id)) {
    if (current.id == budgetId) return true;
    current = tree.byId(current.parentId);
  }
  return false;
}

List<BudgetPlan> _plansOf(Evidence evidence) {
  final builders = <String, _BudgetPlanBuilder>{};
  for (final op in evidence.decisions) {
    switch (op) {
      case BudgetPlanCreated(
        :final planId,
        :final period,
        :final anchorDate,
        :final version,
      ):
        (builders[planId] ??= _BudgetPlanBuilder(
          id: planId,
          period: period,
          anchorDate: anchorDate,
        )).versions.add(version);
      case BudgetPlanRevised(:final planId, :final version):
        builders[planId]?.versions.add(version);
      case BudgetPlanClosed(:final planId, :final effectiveFrom):
        builders[planId]?.stoppedFrom = effectiveFrom;
      default:
        break;
    }
  }
  return [for (final builder in builders.values) builder.build()];
}

final class _BudgetPlanBuilder {
  _BudgetPlanBuilder({
    required this.id,
    required this.period,
    required this.anchorDate,
  });

  final String id;
  final BudgetPeriodUnit period;
  final DateTime anchorDate;
  final List<BudgetPlanVersion> versions = [];
  DateTime? stoppedFrom;

  BudgetPlan build() => BudgetPlan(
    id: id,
    period: period,
    anchorDate: anchorDate,
    versions: versions,
    stoppedFrom: stoppedFrom,
  );
}
