import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';
import 'model/plan_saving.dart';
import 'model/plan_semantics.dart';

/// 汇总所有目标的存入明细。
///
/// 三个来源都算进同一本账：
/// - 新的 [PlanSavedAdjusted] 事件带来源与触发方式；
/// - 旧事件没有来源字段，按「未指定来源的手动调入」读回；
/// - 统一专项目标在语义里存的期初留存（`initialSavedCents`）合成一条
///   `opening` 明细，不再有独立的已攒数字。
PlanSavingLedger derivePlanSavingLedger(
  Evidence evidence,
  PlanSemanticsView semantics, {
  Map<String, int> linkedAmounts = const {},
}) {
  final byGoal = <String, List<PlanSavingRecord>>{};
  void add(PlanSavingRecord record) =>
      byGoal.putIfAbsent(record.goalId, () => []).add(record);

  final hasOpening = <String>{};
  final deletedTxnIds = <String>{};
  for (final op in evidence.decisions) {
    if (op is TxnDeleted) deletedTxnIds.add(op.txnId);
    if (op is TxnRestored) deletedTxnIds.remove(op.txnId);
  }
  for (final op in evidence.decisions) {
    if (op is! PlanSavedAdjusted) continue;
    final linked = op.ledgerTxnId;
    if (linked != null) {
      if (deletedTxnIds.contains(linked)) continue;
      // 传了实际流水金额时以流水为准：已攒跟着流水走，流水没了这条也不算。
      if (linkedAmounts.isNotEmpty && !linkedAmounts.containsKey(linked)) {
        continue;
      }
    }
    final amount = linked == null ? null : linkedAmounts[linked];
    add(
      PlanSavingRecord(
        id: op.id,
        goalId: op.planId,
        deltaCents: amount == null
            ? op.deltaCents
            : (op.deltaCents.isNegative ? -amount : amount),
        occurredOn: op.effectiveOccurredOn,
        source: op.source,
        trigger: op.trigger,
        ledgerTxnId: op.ledgerTxnId,
        note: op.note,
      ),
    );
    if (op.trigger == PlanSavingTrigger.opening) hasOpening.add(op.planId);
  }
  for (final policy in semantics.all) {
    if (policy.usage != PlanUsage.goal) continue;
    if (policy.initialSavedCents <= 0) continue;
    if (hasOpening.contains(policy.nodeId)) continue;
    add(
      PlanSavingRecord(
        id: 'opening:semantics:${policy.nodeId}',
        goalId: policy.nodeId,
        deltaCents: policy.initialSavedCents,
        occurredOn: planBudgetDay(DateTime(1970)),
        source: const PlanSavingSource.opening(),
        trigger: PlanSavingTrigger.opening,
      ),
    );
  }
  return PlanSavingLedger(byGoal);
}

/// 明细上的来源说明，只用于展示。
String planSavingSourceLabel(PlanSavingSource source) => switch (source.kind) {
  PlanSavingSourceKind.freeFunds => '自由资金',
  PlanSavingSourceKind.budget => '支出预算',
  PlanSavingSourceKind.incomeOccurrence => '计划收入',
  PlanSavingSourceKind.account => '账户转入',
  PlanSavingSourceKind.opening => '期初留存',
  PlanSavingSourceKind.unspecified => '未指定来源',
};
