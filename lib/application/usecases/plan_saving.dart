import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_saving.dart';
import '../../domain/derive_plan_semantics.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_saving.dart';
import '../../domain/model/plan_semantics.dart';
import '../session/ledger_session.dart';

/// 记录目标账户的一笔存入 / 调出明细。
///
/// 已攒金额不是独立字段，而是这些明细的合计；每笔都留下来源、发生日和触发方式。
final class PlanSavingUseCase {
  const PlanSavingUseCase({required this.session});

  final LedgerSession session;

  Future<String> record({
    required String goalId,
    required int deltaCents,
    required DateTime occurredOn,
    PlanSavingSource source = const PlanSavingSource.freeFunds(),
    String? note,
    String? ledgerTxnId,
    PlanSavingTrigger trigger = PlanSavingTrigger.manual,
  }) async {
    if (deltaCents == 0) throw ArgumentError('留存变动金额不能为 0');
    late String createdId;
    await session.run((tx) async {
      final budget = derivePlanBudgetView(tx.evidence);
      final node = budget.byId(goalId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final semantics = derivePlanSemantics(tx.evidence);
      final policy = semantics.of(goalId);
      if (policy == null || policy.usage != PlanUsage.goal) {
        throw ArgumentError('只有专项目标可以记录留存明细');
      }
      final saved = derivePlanSavingLedger(
        tx.evidence,
        semantics,
      ).savedCentsOf(goalId);
      if (saved + deltaCents < 0) throw ArgumentError('调出金额不能超过已攒金额');
      _validateSource(source);
      final cleanNote = _optional(note);
      tx.append((id, now) {
        createdId = id;
        return PlanSavedAdjusted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: goalId,
          deltaCents: deltaCents,
          note: cleanNote,
          source: source,
          trigger: trigger,
          occurredOn: occurredOn,
          ledgerTxnId: ledgerTxnId,
        );
      });
    });
    return createdId;
  }

  /// 目标创建时的期初留存：一条来源为「期初留存」的明细，而不是语义上的数字。
  Future<String> recordOpening({
    required String goalId,
    required int amountCents,
    required DateTime occurredOn,
  }) => record(
    goalId: goalId,
    deltaCents: amountCents,
    occurredOn: occurredOn,
    source: const PlanSavingSource.opening(),
    trigger: PlanSavingTrigger.opening,
  );

  void _validateSource(PlanSavingSource source) {
    switch (source.kind) {
      case PlanSavingSourceKind.budget:
        final ref = source.refId;
        if (ref == null || session.planBudgetView.byId(ref) == null) {
          throw ArgumentError('来源预算不存在');
        }
      case PlanSavingSourceKind.account:
        final ref = source.refId;
        if (ref == null ||
            !session.view.accounts.any(
              (account) => account.id == ref && !account.deleted,
            )) {
          throw ArgumentError('来源账户不存在');
        }
      case PlanSavingSourceKind.incomeOccurrence:
        if (source.refId == null) throw ArgumentError('来源收入期次不能为空');
      case PlanSavingSourceKind.freeFunds:
      case PlanSavingSourceKind.opening:
      case PlanSavingSourceKind.unspecified:
        break;
    }
  }

  String? _optional(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
