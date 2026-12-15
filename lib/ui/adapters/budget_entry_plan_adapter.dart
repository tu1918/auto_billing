import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../widgets/budget_entry_dialog.dart';

Future<String> createUnifiedBudgetFromEntry({
  required LedgerSession session,
  required BudgetEntryInput input,
}) async {
  _ensureSupported(input);
  final now = _day(session.now);
  final anchor = input.customPeriod ? now : budgetPlanAnchor(input.period, now);
  final current = budgetPeriodContaining(
    anchor,
    input.period,
    now,
    interval: input.periodInterval,
  );
  final ruleId = await PlanRecurrenceUseCase(session: session).create(
    CreatePlanRecurrence(
      title: _titleFor(input.direction, input.categoryId, session),
      direction: _direction(input.direction),
      amountCents: input.allocatedCents,
      unit: _unit(input.period),
      interval: input.periodInterval,
      anchorDate: anchor,
      defaults: PlanRecurrenceDefaults(
        categoryId: input.scope == BudgetScope.category
            ? input.categoryId
            : null,
        commitment: CommitmentKind.discretionary,
        rolloverPolicy: input.rolloverPolicy,
        dailyPacingEnabled: input.dailyPacingEnabled,
        dailyPaceCents: input.dailyPaceCents,
      ),
    ),
  );
  await PlanRecurrenceUseCase(session: session).materialize(
    MaterializePlanRecurrence(ruleId: ruleId, throughDay: current.start),
  );
  final occurrence = session.planRecurrences
      .occurrencesOf(ruleId)
      .lastWhere((value) => value.period.containsDay(now));
  return occurrence.nodeId;
}

Future<void> reviseUnifiedBudgetFromEntry({
  required LedgerSession session,
  required String nodeId,
  required BudgetReviseInput input,
}) async {
  final node = session.planBudgetView.byId(nodeId);
  if (node == null) throw ArgumentError('统一预算不存在');
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: nodeId,
      title: node.title,
      amountCents: input.allocatedCents,
      period: node.period,
      projection: node.projection,
      effectiveOn: _day(session.now),
    ),
  );
  final current = session.planSemantics.of(nodeId);
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: nodeId,
      categoryId: current?.categoryId,
      counterpartyId: current?.counterpartyId,
      preferredAccountId: current?.preferredAccountId,
      commitment: current?.commitment ?? CommitmentKind.discretionary,
      rolloverPolicy: input.rolloverPolicy,
      dailyPacingEnabled: input.dailyPacingEnabled,
      dailyPaceCents: input.dailyPaceCents ?? current?.dailyPaceCents,
    ),
  );
}

bool isUnifiedBudgetNode(LedgerSession session, String nodeId) =>
    session.planBudgetView.byId(nodeId) != null;

String _titleFor(
  PlanDirection direction,
  String? categoryId,
  LedgerSession session,
) {
  final category = categoryId == null
      ? null
      : session.view.categories.byId(categoryId)?.name;
  return category ?? (direction == PlanDirection.inflow ? '收入预算' : '支出预算');
}

PlanBudgetDirection _direction(PlanDirection value) =>
    value == PlanDirection.inflow
    ? PlanBudgetDirection.inflow
    : PlanBudgetDirection.outflow;

PlanRecurrenceUnit _unit(BudgetPeriodUnit value) => switch (value) {
  BudgetPeriodUnit.day => PlanRecurrenceUnit.day,
  BudgetPeriodUnit.week => PlanRecurrenceUnit.week,
  BudgetPeriodUnit.month => PlanRecurrenceUnit.month,
  BudgetPeriodUnit.quarter => PlanRecurrenceUnit.quarter,
  BudgetPeriodUnit.year => PlanRecurrenceUnit.year,
};

void _ensureSupported(BudgetEntryInput input) {
  if (input.allocatedCents <= 0) {
    throw ArgumentError('预算金额必须大于 0');
  }
  if (input.scope == BudgetScope.category && input.categoryId == null) {
    throw ArgumentError('类目预算必须选择类目');
  }
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
