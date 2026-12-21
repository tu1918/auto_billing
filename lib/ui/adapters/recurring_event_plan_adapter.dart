import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';

Future<String> createRecurringActivity({
  required LedgerSession session,
  required String title,
  required PlanBudgetDirection direction,
  required int amountCents,
  required PlanRecurrenceUnit unit,
  required int interval,
  required DateTime firstDate,
  DateTime? endingOn,
  String? categoryId,
  bool savingPlan = false,
  PlanRecurrenceDefaults? defaults,
  int? maxOccurrences,
}) async {
  final recurrence = PlanRecurrenceUseCase(session: session);
  final ruleId = await recurrence.create(
    CreatePlanRecurrence(
      title: title,
      direction: direction,
      amountCents: amountCents,
      unit: unit,
      interval: interval,
      anchorDate: firstDate,
      endingOn: endingOn,
      maxOccurrences: maxOccurrences,
      placement: PlanRecurrencePlacement.onStartDay,
      defaults:
          defaults ??
          PlanRecurrenceDefaults(
            categoryId: categoryId,
            commitment: CommitmentKind.committed,
            usage: PlanUsage.detail,
            timingCertainty: TimingCertainty.fixed,
            savingPlan: savingPlan,
          ),
    ),
  );
  await recurrence.materialize(
    MaterializePlanRecurrence(
      ruleId: ruleId,
      throughDay: _horizon(session.now),
    ),
  );
  return ruleId;
}

Future<String> replaceRecurringActivity({
  required LedgerSession session,
  required String oldRuleId,
  required String title,
  required PlanBudgetDirection direction,
  required int amountCents,
  required PlanRecurrenceUnit unit,
  required int interval,
  required DateTime firstDate,
  DateTime? endingOn,
  String? categoryId,
  bool savingPlan = false,
  PlanRecurrenceDefaults? defaults,
  int? maxOccurrences,
}) async {
  final recurrence = PlanRecurrenceUseCase(session: session);
  await recurrence.stopAndCloseFuture(
    ruleId: oldRuleId,
    effectiveOn: firstDate,
  );
  return createRecurringActivity(
    session: session,
    title: title,
    direction: direction,
    amountCents: amountCents,
    unit: unit,
    interval: interval,
    firstDate: firstDate,
    endingOn: endingOn,
    categoryId: categoryId,
    savingPlan: savingPlan,
    defaults: defaults,
    maxOccurrences: maxOccurrences,
  );
}

Future<void> deleteRecurringActivity({
  required LedgerSession session,
  required String ruleId,
}) {
  final now = _day(session.now);
  final rule = session.planRecurrences.byId(ruleId);
  final effectiveOn = rule == null
      ? now
      : now.isBefore(rule.effectiveFrom)
      ? _day(rule.effectiveFrom)
      : now;
  return PlanRecurrenceUseCase(session: session)
      .stopAndCloseFuture(ruleId: ruleId, effectiveOn: effectiveOn);
}

List<PlanRecurrenceRule> activeActivityRules(LedgerSession session) {
  final stopped = session.planRecurrences.stoppedOn;
  return [
    for (final rule in session.planRecurrences.current.values)
      if (rule.defaults.usage == PlanUsage.detail &&
          !stopped.containsKey(rule.id))
        rule,
  ]..sort((a, b) => a.title.compareTo(b.title));
}

DateTime _horizon(DateTime now) => DateTime(now.year + 1, now.month, now.day);

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
