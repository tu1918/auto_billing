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
  String? budgetId,
  bool savingPlan = false,
  PlanRecurrenceDefaults? defaults,
  int? maxOccurrences,
  int? baselineCents,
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
      budgetId: budgetId,
      defaults:
          defaults ??
          PlanRecurrenceDefaults(
            categoryId: categoryId,
            usage: PlanUsage.detail,
            timingCertainty: TimingCertainty.fixed,
            savingPlan: savingPlan,
            baselineCents: baselineCents,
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
  String? budgetId,
  bool savingPlan = false,
  PlanRecurrenceDefaults? defaults,
  int? maxOccurrences,
}) async {
  final recurrence = PlanRecurrenceUseCase(session: session);
  // 旧规则连同它的停止状态一起从规则列表里移除：编辑后不再留下「已停止」残影。
  await recurrence.deleteRule(ruleId: oldRuleId, effectiveOn: firstDate);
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
    budgetId: budgetId,
    maxOccurrences: maxOccurrences,
  );
}

/// 删除一条周期计划：未停止的先停止并关闭未来期次，再把它从列表里移除。
///
/// 已经停止的规则也能删除，所以「已停止」不会再变成删不掉的死条目。
Future<void> deleteRecurringActivity({
  required LedgerSession session,
  required String ruleId,
}) =>
    PlanRecurrenceUseCase(session: session)
        .deleteRule(ruleId: ruleId, effectiveOn: _day(session.now));

/// 停止一条周期计划：保留规则行（标记为已停止），可稍后编辑重启或删除。
Future<void> stopRecurringActivity({
  required LedgerSession session,
  required String ruleId,
}) {
  final rule = session.planRecurrences.byId(ruleId);
  if (rule == null) throw ArgumentError('周期规则不存在');
  // 停止日不能早于模板生效日或周期锚点：未来才开始的规则按它自己的起点停。
  var day = _day(session.now);
  final effective = _day(rule.effectiveFrom);
  final anchor = _day(rule.anchorDate);
  if (day.isBefore(effective)) day = effective;
  if (day.isBefore(anchor)) day = anchor;
  return PlanRecurrenceUseCase(session: session)
      .stopAndCloseFuture(ruleId: ruleId, effectiveOn: day);
}

/// 还在生效的周期活动规则（收入 / 支出 / 攒钱）。
List<PlanRecurrenceRule> activeActivityRules(LedgerSession session) => [
  for (final rule in session.planRecurrences.activeRules)
    if (rule.defaults.usage == PlanUsage.detail) rule,
]..sort((a, b) => a.title.compareTo(b.title));

/// 规则管理里可见的周期活动规则：含已停止，不含已删除。
List<PlanRecurrenceRule> visibleActivityRules(LedgerSession session) => [
  for (final rule in session.planRecurrences.visibleRules)
    if (rule.defaults.usage == PlanUsage.detail) rule,
]..sort((a, b) => a.title.compareTo(b.title));

DateTime _horizon(DateTime now) => DateTime(now.year + 1, now.month, now.day);

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
