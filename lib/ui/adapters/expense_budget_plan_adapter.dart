import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';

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
        usage: PlanUsage.activity,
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

Future<void> _makeRoomInParent(
  LedgerSession session,
  String parentId,
  int neededCents,
) async {
  final view = session.planBudgetView;
  final parent = view.byId(parentId);
  if (parent == null) throw ArgumentError('预算父节点不存在');
  var deficit = neededCents - view.availableAt(parentId);
  if (deficit <= 0) return;
  final own = view.ownAmountAt(parentId);
  if (own > 0) {
    final reduce = deficit < own ? deficit : own;
    await PlanBudgetUseCase(session: session).setOwnShare(
      SetPlanBudgetOwnShare(
        nodeId: parentId,
        ownAmountCents: own - reduce,
        effectiveOn: _day(session.now),
      ),
    );
    deficit -= reduce;
  }
  if (deficit <= 0) return;
  if (parent.parentId == null) {
    await PlanBudgetUseCase(session: session).revise(
      RevisePlanBudget(
        nodeId: parentId,
        title: parent.title,
        amountCents: parent.amountCents + deficit,
        period: parent.period,
        projection: parent.projection,
        effectiveOn: _day(session.now),
      ),
    );
  }
}

Future<String> addExpenseBudgetItem({
  required LedgerSession session,
  required String parentId,
  required ExpenseBudgetItemInput item,
  String? categoryId,
}) async {
  await _makeRoomInParent(session, parentId, item.amountCents);
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      parentId: parentId,
      title: item.title,
      direction: PlanBudgetDirection.outflow,
      amountCents: item.amountCents,
      period: PlanBudgetPeriod(start: item.date, end: item.date),
      projection: PlanBudgetByDayProjection(
        entries: [
          PlanBudgetAmountOnDay(day: item.date, amountCents: item.amountCents),
        ],
      ),
      fundFromAncestors: true,
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      commitment: CommitmentKind.committed,
      usage: PlanUsage.activity,
      categoryId: categoryId,
    ),
  );
  return ref.id;
}

Future<void> reviseExpenseBudgetItem({
  required LedgerSession session,
  required String nodeId,
  required ExpenseBudgetItemInput item,
  String? categoryId,
}) async {
  final node = session.planBudgetView.byId(nodeId);
  if (node == null) throw ArgumentError('预算明细不存在');
  final parentId = node.parentId;
  if (parentId != null && item.amountCents > node.amountCents) {
    await _makeRoomInParent(
      session,
      parentId,
      item.amountCents - node.amountCents,
    );
  }
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: nodeId,
      title: item.title,
      amountCents: item.amountCents,
      period: PlanBudgetPeriod(start: item.date, end: item.date),
      projection: PlanBudgetByDayProjection(
        entries: [
          PlanBudgetAmountOnDay(day: item.date, amountCents: item.amountCents),
        ],
      ),
      effectiveOn: _day(session.now),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: nodeId,
      commitment: CommitmentKind.committed,
      usage: PlanUsage.activity,
      categoryId: categoryId,
    ),
  );
}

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
  await usecase.sealTree(
    SealPlanBudget(nodeId: nodeId, effectiveOn: _day(session.now)),
  );
  for (final companionId in companions) {
    if (session.planBudgetView.byId(companionId) == null) continue;
    await usecase.sealTree(
      SealPlanBudget(nodeId: companionId, effectiveOn: _day(session.now)),
    );
  }
}

Future<void> deleteExpenseBudgetItem({
  required LedgerSession session,
  required String nodeId,
}) => PlanBudgetUseCase(session: session)
    .sealTree(SealPlanBudget(nodeId: nodeId, effectiveOn: _day(session.now)));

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
