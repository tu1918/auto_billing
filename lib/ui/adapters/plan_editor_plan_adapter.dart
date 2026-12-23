import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_saving.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';

final class PlanGoalItemInput {
  const PlanGoalItemInput({
    required this.title,
    required this.amountCents,
    required this.date,
  });

  final String title;
  final int amountCents;
  final DateTime date;
}

Future<String> createUnifiedGoalFromEditor({
  required LedgerSession session,
  required PlanSpec spec,
  List<PlanGoalItemInput> items = const [],
  int initialSavedCents = 0,
}) async {
  final start = _day(spec.startAt ?? session.now);
  final periodic = spec.periodicSaveCents;
  final calculatedEnd = periodic != null && spec.targetCents != null
      ? _addMonths(start, _ceilDiv(spec.targetCents!, periodic))
      : null;
  final rawEnd = spec.endAt ?? calculatedEnd;
  final end = rawEnd == null ? null : _day(rawEnd);
  if (end != null && end.isBefore(start)) {
    throw ArgumentError('目标结束日期不能早于开始日期');
  }

  final direction = spec.targetDirection == PlanTargetDirection.inflow
      ? PlanBudgetDirection.inflow
      : PlanBudgetDirection.outflow;
  final itemTotal = items.fold(0, (sum, item) => sum + item.amountCents);
  final target = spec.targetCents;
  final amount =
      target ??
      (itemTotal > 0 ? itemTotal : throw ArgumentError('目标金额和明细金额不能同时为空'));
  if (amount <= 0) throw ArgumentError('目标金额必须大于 0');

  final own = direction == PlanBudgetDirection.inflow
      ? amount
      : (itemTotal == 0
            ? amount
            : (amount > itemTotal ? amount - itemTotal : 0));
  final total = own + itemTotal;
  final root = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: spec.title,
      direction: direction,
      amountCents: total,
      ownAmountCents: own,
      period: PlanBudgetPeriod(start: start, end: end),
      projection: const PlanBudgetStraightLineProjection(),
    ),
  );
  await _configure(
    session,
    root.id,
    spec,
    goalTargetCents: spec.targetCents,
  );
  if (initialSavedCents > 0) {
    await PlanSavingUseCase(session: session).recordOpening(
      goalId: root.id,
      amountCents: initialSavedCents,
      occurredOn: start,
    );
  }

  for (final item in items) {
    final day = _day(item.date);
    final child = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        parentId: root.id,
        title: item.title,
        direction: PlanBudgetDirection.outflow,
        amountCents: item.amountCents,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(day: day, amountCents: item.amountCents),
          ],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: child.id,
        commitment: CommitmentKind.discretionary,
        usage: PlanUsage.detail,
      ),
    );
  }
  return root.id;
}

Future<void> reviseUnifiedGoalFromEditor({
  required LedgerSession session,
  required String nodeId,
  required PlanSpec spec,
  int? periodicSaveCents,
  bool? savingPlan,
  bool? savingAuto,
  Map<String, int>? savingSourceBudgets,
}) async {
  final node = session.planBudgetView.byId(nodeId);
  if (node == null) throw ArgumentError('统一专项目标不存在');
  final periodic = spec.periodicSaveCents;
  final start = _day(spec.startAt ?? session.now);
  final calculatedEnd = periodic != null && spec.targetCents != null
      ? _addMonths(start, _ceilDiv(spec.targetCents!, periodic))
      : null;
  final rawEnd = spec.endAt ?? calculatedEnd;
  final end = rawEnd == null ? null : _day(rawEnd);
  if (end != null && end.isBefore(start)) {
    throw ArgumentError('目标结束日期不能早于开始日期');
  }
  // 没有目标（随意攒 / 固定每月攒）时不留目标额度，传 null 的 targetDirection
  // 明确表示「这个计划没有目标」。
  final target =
      spec.targetCents ?? (spec.targetDirection == null ? 0 : node.amountCents);
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: nodeId,
      title: spec.title,
      amountCents: target + _allocatedToChildren(session, nodeId),
      period: PlanBudgetPeriod(start: start, end: end),
      projection: node.projection,
      effectiveOn: _day(session.now),
    ),
  );
  final current = session.planSemantics.of(nodeId);
  await _configure(
    session,
    nodeId,
    PlanSpec(
      title: spec.title,
      startAt: spec.startAt,
      endAt: spec.endAt,
      targetCents: spec.targetCents,
      targetDirection: spec.targetDirection,
      sinkingMode: spec.sinkingMode,
      periodicSaveCents: periodicSaveCents ?? spec.periodicSaveCents,
      fundedByBudgetId: spec.fundedByBudgetId,
      priority: spec.priority,
      collect: spec.collect,
      collectCategoryId: spec.collectCategoryId,
    ),
    initialSavedCents: current?.initialSavedCents ?? 0,
    goalTargetCents: spec.targetCents,
    servesBudgetId: current?.servesBudgetId,
    savingPlan: savingPlan ?? current?.savingPlan ?? false,
    savingAuto: savingAuto ?? current?.savingAuto ?? false,
    savingSourceBudgets:
        savingSourceBudgets ?? current?.savingSourceBudgets ?? const {},
  );
}

int _allocatedToChildren(LedgerSession session, String nodeId) =>
    session.planBudgetView.allocatedByParent(nodeId);

Future<void> _configure(
  LedgerSession session,
  String nodeId,
  PlanSpec spec, {
  String? categoryId,
  int initialSavedCents = 0,
  int? goalTargetCents,
  String? servesBudgetId,
  bool savingPlan = false,
  bool savingAuto = false,
  Map<String, int> savingSourceBudgets = const {},
}) => PlanSemanticsUseCase(session: session).configure(
  ConfigurePlanSemantics(
    nodeId: nodeId,
    categoryId: categoryId ?? spec.collectCategoryId,
    commitment: CommitmentKind.committed,
    usage: PlanUsage.goal,
    sinkingMode: spec.sinkingMode,
    periodicSaveCents: spec.periodicSaveCents,
    fundedByBudgetId: spec.fundedByBudgetId,
    priority: spec.priority,
    collect: spec.collect,
    collectCategoryId: spec.collectCategoryId,
    initialSavedCents: initialSavedCents,
    goalTargetCents: goalTargetCents,
    servesBudgetId: servesBudgetId,
    savingPlan: savingPlan,
    savingAuto: savingAuto,
    savingSourceBudgets: savingSourceBudgets,
  ),
);

int _ceilDiv(int value, int divisor) =>
    divisor == 0 ? 0 : (value + divisor - 1) ~/ divisor;

DateTime _addMonths(DateTime value, int months) {
  final total = value.month - 1 + months;
  final year = value.year + total ~/ 12;
  final month = total % 12 + 1;
  final last = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, value.day > last ? last : value.day);
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

/// 收入页新建一次性收入计划或收入目标：写入统一计划树并配置语义。
Future<String> createUnifiedIncomePlan({
  required LedgerSession session,
  required String title,
  required int amountCents,
  required DateTime day,
  DateTime? end,
  bool target = false,
  int? baselineCents,
}) async {
  final start = _day(day);
  final period = target
      ? PlanBudgetPeriod(start: start, end: end == null ? null : _day(end))
      : PlanBudgetPeriod(start: start, end: start);
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: title,
      direction: PlanBudgetDirection.inflow,
      amountCents: amountCents,
      period: period,
      projection: target
          ? const PlanBudgetStraightLineProjection()
          : PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(day: start, amountCents: amountCents),
              ],
            ),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      commitment: CommitmentKind.discretionary,
      usage: target ? PlanUsage.budget : PlanUsage.detail,
      baselineCents: target ? null : baselineCents,
    ),
  );
  return ref.id;
}

/// 攒钱计划的创建方式：目标攒（有目标金额与目标日期）、固定每月攒（没有目标）、
/// 随意攒（想攒多少攒多少）。
enum SavingPlanCreateMode { goal, fixedMonthly, free }

/// 新建攒钱计划：目标攒按目标金额和目标日建专项目标；固定每月攒与随意攒
/// 只建一个额度为 0 的攒钱容器，金额来自存入明细。
Future<String> createUnifiedSavingPlan({
  required LedgerSession session,
  required String title,
  required SavingPlanCreateMode mode,
  DateTime? startAt,
  DateTime? endAt,
  int? targetCents,
  int? monthlyCents,
  int initialSavedCents = 0,
  bool autoSave = false,
  Map<String, int> sourceBudgets = const {},
}) async {
  final cleanTitle = title.trim();
  if (cleanTitle.isEmpty) throw ArgumentError('计划名称不能为空');
  final start = _day(startAt ?? session.now);
  final goal = mode == SavingPlanCreateMode.goal;
  final amount = goal ? (targetCents ?? 0) : 0;
  if (goal && amount <= 0) throw ArgumentError('目标金额必须大于 0');
  final end = goal && endAt != null ? _day(endAt) : null;
  if (end != null && end.isBefore(start)) {
    throw ArgumentError('目标日期不能早于开始日期');
  }
  if ((mode == SavingPlanCreateMode.goal ||
          mode == SavingPlanCreateMode.fixedMonthly) &&
      (monthlyCents == null || monthlyCents <= 0)) {
    throw ArgumentError('每月攒钱金额必须大于 0');
  }
  final root = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: cleanTitle,
      direction: PlanBudgetDirection.inflow,
      amountCents: amount,
      ownAmountCents: amount,
      period: PlanBudgetPeriod(start: start, end: end),
      projection: const PlanBudgetStraightLineProjection(),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: root.id,
      commitment: CommitmentKind.committed,
      usage: PlanUsage.goal,
      // 目标攒与固定每月攒都带每月攒钱金额；随意攒没有固定金额。
      periodicSaveCents: mode == SavingPlanCreateMode.free
          ? null
          : monthlyCents,
      goalTargetCents: goal ? amount : null,
      savingPlan: true,
      savingAuto: autoSave,
      savingSourceBudgets: sourceBudgets,
    ),
  );
  if (initialSavedCents > 0) {
    await PlanSavingUseCase(session: session).recordOpening(
      goalId: root.id,
      amountCents: initialSavedCents,
      occurredOn: start,
    );
  }
  return root.id;
}
