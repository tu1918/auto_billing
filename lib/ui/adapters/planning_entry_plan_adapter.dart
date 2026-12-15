import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../widgets/planning_entry_dialog.dart';
import '../widgets/recurring_params_dialog.dart';

/// 把一次性或周期收支表单接到统一计划预算。
///
/// 转账、应收和应付仍是账户与往来事实，返回 `null` 交还给专用用例。
Future<String?> createUnifiedActivityFromPlanningEntry({
  required LedgerSession session,
  required PlanningEntryInput input,
}) async {
  if (input.kind != PlanKind.expense && input.kind != PlanKind.income) {
    return null;
  }
  final title = input.title.trim();
  if (title.isEmpty) throw ArgumentError('计划名称不能为空');
  if (input.amountCents <= 0) throw ArgumentError('金额必须大于 0');
  if (input.windowDays < 0) throw ArgumentError('浮动天数不能为负');
  final direction = input.kind == PlanKind.income
      ? PlanBudgetDirection.inflow
      : PlanBudgetDirection.outflow;
  final firstDay = _day(input.firstDueAt);
  final commitment = input.repeat || input.committed
      ? CommitmentKind.committed
      : CommitmentKind.discretionary;
  final timing = input.windowDays > 0
      ? TimingCertainty.likely
      : TimingCertainty.fixed;

  if (input.repeat) {
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: title,
        direction: direction,
        amountCents: input.amountCents,
        unit: _unit(input.recurrence.unit),
        interval: input.recurrence.interval,
        anchorDate: firstDay,
        endingOn: input.endDate,
        placement: PlanRecurrencePlacement.onStartDay,
        defaults: PlanRecurrenceDefaults(
          categoryId: input.categoryId,
          preferredAccountId: input.accountId,
          commitment: commitment,
          usage: PlanUsage.activity,
          timingCertainty: timing,
          windowDays: input.windowDays,
        ),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(ruleId: ruleId, throughDay: firstDay),
    );
    return session.planRecurrences.occurrencesOf(ruleId).first.nodeId;
  }

  final end = DateTime(
    firstDay.year,
    firstDay.month,
    firstDay.day + input.windowDays,
  );
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: title,
      direction: direction,
      amountCents: input.amountCents,
      period: PlanBudgetPeriod(start: firstDay, end: end),
      projection: input.windowDays == 0
          ? PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: firstDay,
                  amountCents: input.amountCents,
                ),
              ],
            )
          : const PlanBudgetStraightLineProjection(),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      categoryId: input.categoryId,
      preferredAccountId: input.accountId,
      commitment: commitment,
      usage: PlanUsage.activity,
      timingCertainty: timing,
      windowDays: input.windowDays,
    ),
  );
  return ref.id;
}

Future<String?> createUnifiedRecurringFromTxn({
  required LedgerSession session,
  required RecurringFromTxn input,
}) async {
  if ((input.kind != PlanKind.expense && input.kind != PlanKind.income) ||
      input.advanceId != null ||
      input.sourceTxnId.isNotEmpty) {
    return null;
  }
  final firstDay = _day(input.firstDueAt);
  final ruleId = await PlanRecurrenceUseCase(session: session).create(
    CreatePlanRecurrence(
      title: input.title.trim(),
      direction: input.kind == PlanKind.income
          ? PlanBudgetDirection.inflow
          : PlanBudgetDirection.outflow,
      amountCents: input.amountCents,
      unit: _unit(input.recurrence.unit),
      interval: input.recurrence.interval,
      anchorDate: firstDay,
      endingOn: input.endDate,
      placement: PlanRecurrencePlacement.onStartDay,
      defaults: PlanRecurrenceDefaults(
        categoryId: input.categoryId,
        preferredAccountId: input.accountId,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.activity,
        timingCertainty: TimingCertainty.fixed,
        sourceTxnId: input.sourceTxnId,
      ),
    ),
  );
  await PlanRecurrenceUseCase(session: session).materialize(
    MaterializePlanRecurrence(ruleId: ruleId, throughDay: firstDay),
  );
  return ruleId;
}

Future<void> reviseUnifiedRecurringFromTxn({
  required LedgerSession session,
  required String ruleId,
  required RecurringFromTxn input,
}) async {
  final current = session.planRecurrences.byId(ruleId);
  if (current == null) throw ArgumentError('统一周期规则不存在');
  final unit = _unit(input.recurrence.unit);
  if (current.unit != unit || current.interval != input.recurrence.interval) {
    throw ArgumentError('统一周期规则需要先停止旧规则，再按新频率创建');
  }
  await PlanRecurrenceUseCase(session: session).revise(
    RevisePlanRecurrence(
      ruleId: ruleId,
      effectiveFrom: _day(input.firstDueAt),
      title: input.title,
      amountCents: input.amountCents,
      ownAmountCents: input.amountCents,
      placement: PlanRecurrencePlacement.onStartDay,
      endingOn: input.endDate,
      defaults: PlanRecurrenceDefaults(
        categoryId: input.categoryId,
        preferredAccountId: input.accountId,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.activity,
        timingCertainty: TimingCertainty.fixed,
        sourceTxnId: input.sourceTxnId,
      ),
    ),
  );
}

Future<void> stopUnifiedRecurrence({
  required LedgerSession session,
  required String ruleId,
  required DateTime effectiveFrom,
}) =>
    PlanRecurrenceUseCase(session: session)
        .stop(StopPlanRecurrence(ruleId: ruleId, effectiveOn: effectiveFrom));

bool isUnifiedRecurrenceRule(LedgerSession session, String ruleId) =>
    session.planRecurrences.byId(ruleId) != null;

PlanRecurrenceUnit _unit(RecurrenceUnit unit) => switch (unit) {
  RecurrenceUnit.week => PlanRecurrenceUnit.week,
  RecurrenceUnit.month => PlanRecurrenceUnit.month,
  RecurrenceUnit.year => PlanRecurrenceUnit.year,
};

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
