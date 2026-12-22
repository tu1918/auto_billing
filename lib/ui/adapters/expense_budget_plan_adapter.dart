import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import 'plan_tree_adapter.dart';

final class ExpenseBudgetItemInput {
  const ExpenseBudgetItemInput({
    required this.title,
    required this.amountCents,
    required this.date,
  });

  final String title;
  final int amountCents;
  final DateTime date;
}

Future<String> createExpenseBudgetTree({
  required LedgerSession session,
  required String title,
  required PlanBudgetPeriod period,
  required int totalCents,
  required int ownCents,
  required List<ExpenseBudgetItemInput> items,
  String? categoryId,
  bool dailyPacingEnabled = true,
}) async {
  final ref = await PlanBudgetUseCase(session: session).createTree(
    CreatePlanBudgetTree(
      root: CreatePlanBudget(
        title: title,
        direction: PlanBudgetDirection.outflow,
        amountCents: totalCents,
        ownAmountCents: ownCents,
        period: period,
        projection: const PlanBudgetStraightLineProjection(),
      ),
      children: [
        for (final item in items)
          CreatePlanBudget(
            title: item.title,
            direction: PlanBudgetDirection.outflow,
            amountCents: item.amountCents,
            period: PlanBudgetPeriod(start: item.date, end: item.date),
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: item.date,
                  amountCents: item.amountCents,
                ),
              ],
            ),
          ),
      ],
    ),
  );
  final semantics = PlanSemanticsUseCase(session: session);
  await semantics.configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      commitment: CommitmentKind.discretionary,
      usage: PlanUsage.budget,
      categoryId: categoryId,
      dailyPacingEnabled: dailyPacingEnabled,
    ),
  );
  for (final child in session.planBudgetView.childrenOf(ref.id)) {
    await semantics.configure(
      ConfigurePlanSemantics(
        nodeId: child.id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.detail,
        categoryId: categoryId,
      ),
    );
  }
  return ref.id;
}

Future<void> reviseExpenseBudgetHeader({
  required LedgerSession session,
  required String nodeId,
  required String title,
  required int amountCents,
  required PlanBudgetPeriod period,
  String? categoryId,
  bool dailyPacingEnabled = true,
}) async {
  final node = session.planBudgetView.byId(nodeId);
  if (node == null) throw ArgumentError('预算不存在');
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: nodeId,
      title: title,
      amountCents: amountCents,
      period: period,
      projection: node.projection,
      effectiveOn: _day(session.now),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: nodeId,
      commitment: CommitmentKind.discretionary,
      usage: PlanUsage.budget,
      categoryId: categoryId,
      dailyPacingEnabled: dailyPacingEnabled,
    ),
  );
}

/// 预算明细就是一笔待收 / 待支出，走统一计划树的明细写入。
Future<String> addExpenseBudgetItem({
  required LedgerSession session,
  required String parentId,
  required ExpenseBudgetItemInput item,
  String? categoryId,
}) => addPlanDetail(
  session: session,
  parentId: parentId,
  title: item.title,
  amountCents: item.amountCents,
  date: item.date,
  categoryId: categoryId,
  commitment: CommitmentKind.committed,
);

Future<void> reviseExpenseBudgetItem({
  required LedgerSession session,
  required String nodeId,
  required ExpenseBudgetItemInput item,
  String? categoryId,
}) => revisePlanDetail(
  session: session,
  nodeId: nodeId,
  title: item.title,
  amountCents: item.amountCents,
  date: item.date,
  categoryId: categoryId,
);

Future<void> deleteExpenseBudgetTree({
  required LedgerSession session,
  required String nodeId,
}) async {
  final companions = [
    for (final policy in session.planSemantics.all)
      if (policy.servesBudgetId == nodeId && policy.usage == PlanUsage.goal)
        policy.nodeId,
  ];
  final usecase = PlanBudgetUseCase(session: session);
  await usecase.deleteTree(
    SealPlanBudget(nodeId: nodeId, effectiveOn: _day(session.now)),
  );
  for (final companionId in companions) {
    if (session.planBudgetView.byId(companionId) == null) continue;
    await usecase.deleteTree(
      SealPlanBudget(nodeId: companionId, effectiveOn: _day(session.now)),
    );
  }
}

Future<void> deleteExpenseBudgetItem({
  required LedgerSession session,
  required String nodeId,
}) => deletePlanDetail(session: session, nodeId: nodeId);

Future<String?> createCompanionSavingPlan({
  required LedgerSession session,
  required String budgetId,
  required String title,
  required int amountCents,
  required DateTime start,
  required DateTime end,
}) async {
  if (end.isBefore(start)) return null;
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: title,
      direction: PlanBudgetDirection.inflow,
      amountCents: amountCents,
      period: PlanBudgetPeriod(start: start, end: end),
      projection: const PlanBudgetStraightLineProjection(),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      commitment: CommitmentKind.committed,
      usage: PlanUsage.goal,
      goalTargetCents: amountCents,
      servesBudgetId: budgetId,
    ),
  );
  return ref.id;
}

String? companionSavingNodeId(LedgerSession session, String budgetId) {
  for (final policy in session.planSemantics.all) {
    if (policy.servesBudgetId == budgetId && policy.usage == PlanUsage.goal) {
      return policy.nodeId;
    }
  }
  return null;
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

/// 修订支出目标（usage = goal 的支出方向节点）。
///
/// 目标金额是可选的：没填目标时总额就是明细合计；填了目标时「自己负责」
/// 的额度是目标超出明细的那部分，两者不重复计入总额。
Future<void> reviseExpenseGoalFromEditor({
  required LedgerSession session,
  required String nodeId,
  required String title,
  required PlanBudgetPeriod period,
  required int? targetCents,
  required bool sinkingMode,
}) async {
  final view = session.planBudgetView;
  final node = view.byId(nodeId);
  if (node == null) throw ArgumentError('支出计划不存在');
  final allocated = view.allocatedByParent(nodeId);
  final own = targetCents == null
      ? 0
      : (targetCents > allocated ? targetCents - allocated : 0);
  final total = own + allocated > 0 ? own + allocated : node.amountCents;
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: nodeId,
      title: title,
      amountCents: total,
      ownAmountCents: own,
      period: period,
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
      commitment: current?.commitment ?? CommitmentKind.committed,
      rolloverPolicy: current?.rolloverPolicy ?? BudgetRolloverPolicy.none,
      dailyPacingEnabled: current?.dailyPacingEnabled ?? true,
      dailyPaceCents: current?.dailyPaceCents,
      usage: PlanUsage.goal,
      timingCertainty: current?.timingCertainty ?? TimingCertainty.fixed,
      windowDays: current?.windowDays ?? 0,
      sinkingMode: sinkingMode,
      periodicSaveCents: current?.periodicSaveCents,
      fundedByBudgetId: current?.fundedByBudgetId,
      priority: current?.priority ?? PlanPriority.normal,
      collect: current?.collect ?? PlanCollect.none,
      collectCategoryId: current?.collectCategoryId,
      initialSavedCents: current?.initialSavedCents ?? 0,
      goalTargetCents: targetCents,
      sourceTxnId: current?.sourceTxnId,
      servesBudgetId: current?.servesBudgetId,
      savingPlan: current?.savingPlan ?? false,
    ),
  );
}
