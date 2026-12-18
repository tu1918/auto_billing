import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/plan_semantics.dart';

DateTime planTreeDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 为新的子计划腾出父计划额度：先让父计划自己负责的部分让位，
/// 仍不足且父计划是根时按「追加」扩大父计划总额；更上层的未分配额度
/// 交给创建命令的 fundFromAncestors 沿父链借调。
///
/// 逐日投影的合计必须等于自己负责的额度，让出额度和投影缩放必须在同一次
/// 修订里生效，否则中间状态会违反计划树不变量。
Future<void> makeRoomInParent(
  LedgerSession session,
  String parentId,
  int neededCents,
) async {
  final view = session.planBudgetView;
  final parent = view.byId(parentId);
  if (parent == null) throw ArgumentError('父计划不存在');
  var deficit = neededCents - view.availableAt(parentId);
  if (deficit <= 0) return;
  final own = view.ownAmountAt(parentId);
  final reduce = own <= 0 ? 0 : (deficit < own ? deficit : own);
  final newOwn = own - reduce;
  deficit -= reduce;
  final grow = deficit > 0 && parent.parentId == null ? deficit : 0;
  if (reduce == 0 && grow == 0) return;
  await PlanBudgetUseCase(session: session).revise(
    RevisePlanBudget(
      nodeId: parentId,
      title: parent.title,
      amountCents: parent.amountCents + grow,
      ownAmountCents: newOwn,
      period: parent.period,
      projection: _projectionAfterOwnChange(
        parent,
        newOwn,
        parent.parentId == null,
      ),
      effectiveOn: planTreeDay(session.now),
    ),
  );
}

/// 自己负责的额度变化后，把逐日投影按同一比例缩放；额度归零时逐日投影
/// 无法表达，根计划退回平摊，子计划留空沿父链继承。
PlanBudgetProjection? _projectionAfterOwnChange(
  PlanBudgetNode parent,
  int newOwnCents,
  bool isRoot,
) {
  final projection = parent.projection;
  if (projection is! PlanBudgetByDayProjection) return projection;
  if (newOwnCents <= 0) {
    return isRoot ? const PlanBudgetStraightLineProjection() : null;
  }
  final oldOwn = projection.entries.fold<int>(
    0,
    (sum, entry) => sum + entry.amountCents,
  );
  if (oldOwn <= 0) return projection;
  final entries = <PlanBudgetAmountOnDay>[];
  var scaled = 0;
  for (final entry in projection.entries) {
    final cents = entry.amountCents * newOwnCents ~/ oldOwn;
    scaled += cents;
    entries.add(PlanBudgetAmountOnDay(day: entry.day, amountCents: cents));
  }
  final last = entries.length - 1;
  entries[last] = PlanBudgetAmountOnDay(
    day: entries[last].day,
    amountCents: entries[last].amountCents + (newOwnCents - scaled),
  );
  entries.removeWhere((entry) => entry.amountCents <= 0);
  if (entries.isEmpty) return const PlanBudgetStraightLineProjection();
  return PlanBudgetByDayProjection(entries: entries);
}

/// 在已有计划下新增子计划：额度从父计划让出，语义默认继承父计划。
///
/// 父计划长出子计划后不再是叶子，预计落点账户只允许留在叶子上，
/// 因此父计划原有的账户关联会一并清掉（对话框里默认预填给新子计划）。
Future<String> addSubPlan({
  required LedgerSession session,
  required String parentId,
  required String title,
  required int amountCents,
  required DateTime start,
  required DateTime end,
  String? categoryId,
  String? preferredAccountId,
  CommitmentKind? commitment,
}) async {
  final view = session.planBudgetView;
  final parent = view.byId(parentId);
  if (parent == null) throw ArgumentError('父计划不存在');
  final parentPolicy = session.planSemantics.of(parentId);
  await makeRoomInParent(session, parentId, amountCents);
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      parentId: parentId,
      title: title,
      direction: parent.direction,
      amountCents: amountCents,
      period: PlanBudgetPeriod(
        start: planTreeDay(start),
        end: planTreeDay(end),
      ),
      projection: planTreeDay(start) == planTreeDay(end)
          ? PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: planTreeDay(start),
                  amountCents: amountCents,
                ),
              ],
            )
          : const PlanBudgetStraightLineProjection(),
      fundFromAncestors: true,
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      commitment:
          commitment ??
          parentPolicy?.commitment ??
          CommitmentKind.discretionary,
      usage: PlanUsage.activity,
      categoryId: categoryId ?? parentPolicy?.categoryId,
      preferredAccountId: preferredAccountId,
      timingCertainty: parentPolicy?.timingCertainty ?? TimingCertainty.fixed,
    ),
  );
  if (parentPolicy?.preferredAccountId != null) {
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: parentId,
        commitment: parentPolicy!.commitment,
        categoryId: parentPolicy.categoryId,
        counterpartyId: parentPolicy.counterpartyId,
        rolloverPolicy: parentPolicy.rolloverPolicy,
        dailyPacingEnabled: parentPolicy.dailyPacingEnabled,
        dailyPaceCents: parentPolicy.dailyPaceCents,
        usage: parentPolicy.usage,
        timingCertainty: parentPolicy.timingCertainty,
        windowDays: parentPolicy.windowDays,
        sinkingMode: parentPolicy.sinkingMode,
        periodicSaveCents: parentPolicy.periodicSaveCents,
        fundedByBudgetId: parentPolicy.fundedByBudgetId,
        priority: parentPolicy.priority,
        collect: parentPolicy.collect,
        collectCategoryId: parentPolicy.collectCategoryId,
        initialSavedCents: parentPolicy.initialSavedCents,
        goalTargetCents: parentPolicy.goalTargetCents,
        sourceTxnId: parentPolicy.sourceTxnId,
        servesBudgetId: parentPolicy.servesBudgetId,
        savingPlan: parentPolicy.savingPlan,
      ),
    );
  }
  return ref.id;
}
