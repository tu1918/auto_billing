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
  final paceCents = _revisedDailyPaceCents(
    input.dailyPaceCents,
    session.planSemantics.of(nodeId)?.dailyPaceCents,
  );
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: nodeId,
      title: node.title,
      amountCents: input.allocatedCents,
      ownAmountCents: _revisedOwnCents(session, node, input.allocatedCents),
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
      rolloverPolicy: input.rolloverPolicy,
      dailyPacingEnabled: input.dailyPacingEnabled,
      dailyPaceCents: paceCents,
    ),
  );

  // 预算设置是周期生成的规则，不是计划实例：从这一期起，把规则模板以及已经
  // 物化的后续期次一起改掉（这期及以后一起改）。
  final ruleId = budgetRuleIdOfNode(session, nodeId);
  if (ruleId == null) return;
  final rule = session.planRecurrences.byId(ruleId);
  if (rule == null || rule.defaults.usage != PlanUsage.budget) return;
  if (!session.planRecurrences.stoppedOn.containsKey(ruleId)) {
    await PlanRecurrenceUseCase(session: session).revise(
      RevisePlanRecurrence(
        ruleId: ruleId,
        effectiveFrom: _day(session.now),
        title: rule.title,
        amountCents: input.allocatedCents,
        ownAmountCents: _revisedOwnCents(session, node, input.allocatedCents),
        placement: rule.placement,
        endingOn: rule.endingOn,
        maxOccurrences: rule.maxOccurrences,
        budgetId: rule.budgetId,
        defaults: PlanRecurrenceDefaults(
          categoryId: rule.defaults.categoryId,
          counterpartyId: rule.defaults.counterpartyId,
          preferredAccountId: rule.defaults.preferredAccountId,
          rolloverPolicy: input.rolloverPolicy,
          dailyPacingEnabled: input.dailyPacingEnabled,
          dailyPaceCents: paceCents,
          usage: rule.defaults.usage,
          timingCertainty: rule.defaults.timingCertainty,
          windowDays: rule.defaults.windowDays,
          sourceTxnId: rule.defaults.sourceTxnId,
          savingPlan: rule.defaults.savingPlan,
          baselineCents: rule.defaults.baselineCents,
        ),
      ),
    );
  }
  await _reviseLaterBudgetOccurrences(
    session: session,
    ruleId: ruleId,
    fromStart: node.period.start,
    nodeId: nodeId,
    input: input,
  );
}

/// 物化出来的期次对应的预算规则；不是规则期次返回空。
String? budgetRuleIdOfNode(LedgerSession session, String nodeId) {
  for (final entry in session.planRecurrences.occurrences.entries) {
    for (final occurrence in entry.value) {
      if (occurrence.nodeId == nodeId) return entry.key;
    }
  }
  return null;
}

/// 修订后自己负责的额度：原先自己负责多少就还是多少（纯自己负责的跟着总额走）。
int _revisedOwnCents(LedgerSession session, PlanBudgetNode node, int amountCents) {
  final own = session.planBudgetView.ownAmountAt(node.id);
  if (own == node.amountCents) return amountCents;
  return own > amountCents ? amountCents : own;
}

int? _revisedDailyPaceCents(int? requested, int? current) {
  if (requested == null) return current;
  return requested <= 0 ? null : requested;
}

/// 「这期及以后一起改」：已物化的后续期次也跟着改，不等下次物化。
Future<void> _reviseLaterBudgetOccurrences({
  required LedgerSession session,
  required String ruleId,
  required DateTime fromStart,
  required String nodeId,
  required BudgetReviseInput input,
}) async {
  final later = [
    for (final occurrence in session.planRecurrences.occurrencesOf(ruleId))
      if (occurrence.nodeId != nodeId &&
          !occurrence.period.start.isBefore(fromStart))
        occurrence,
  ];
  for (final occurrence in later) {
    final node = session.planBudgetView.byId(occurrence.nodeId);
    if (node == null) continue;
    await PlanBudgetUseCase(session: session).revise(
      RevisePlanBudget(
        nodeId: node.id,
        title: node.title,
        amountCents: input.allocatedCents,
        ownAmountCents: _revisedOwnCents(session, node, input.allocatedCents),
        period: node.period,
        projection: node.projection,
        effectiveOn: _day(session.now),
      ),
    );
    final current = session.planSemantics.of(node.id);
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: node.id,
        categoryId: current?.categoryId,
        counterpartyId: current?.counterpartyId,
        preferredAccountId: current?.preferredAccountId,
        rolloverPolicy: input.rolloverPolicy,
        dailyPacingEnabled: input.dailyPacingEnabled,
        dailyPaceCents: _revisedDailyPaceCents(
          input.dailyPaceCents,
          current?.dailyPaceCents,
        ),
      ),
    );
  }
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
