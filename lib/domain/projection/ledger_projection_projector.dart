import '../derivation_config.dart';
import '../derive.dart';
import '../derive_plan_budget.dart';
import '../fold.dart';
import '../model/op.dart';
import '../model/plan_budget.dart';
import 'ledger_projection.dart';

abstract interface class LedgerProjector {
  LedgerProjectionBatch applyAll(List<Op> ops);

  LedgerProjectionBatch apply(Op op);

  LedgerStateProjection rebuild(List<Op> ops);
}

/// 纯 Dart 核心投影器。
///
/// Phase 2 的 `rebuild` 先利用现有派生结果建立实体快照，再按事件顺序重放
/// 流水生命周期，从而保留 merge/split 等不再出现在最终 LedgerView 中的行。
/// 后续同事务写入会逐步把普通写入路径改为真正的增量 apply。
final class LedgerProjectionProjector implements LedgerProjector {
  LedgerProjectionProjector({
    DerivationConfig config = const DerivationConfig(),
    DateTime Function()? clock,
  }) : _config = config,
       _clock = clock ?? DateTime.now;

  final DerivationConfig _config;
  final DateTime Function() _clock;

  List<Op> _ops = const [];
  @override
  LedgerProjectionBatch apply(Op op) => applyAll([op]);

  @override
  LedgerProjectionBatch applyAll(List<Op> ops) {
    final next = rebuild([..._ops, ...ops]);
    return LedgerProjectionBatch(projection: next);
  }

  @override
  LedgerStateProjection rebuild(List<Op> ops) {
    final events = List<Op>.unmodifiable(ops);
    final evidence = fold(events);
    final ledger = derive(evidence, _config);
    final plans = derivePlanBudgetView(evidence).nodes;

    final deletedTxns = <String, DateTime>{};
    final revokedSettlements = <String>{};
    final planHistory = <String, PlanBudgetNode>{};
    for (final op in evidence.decisions) {
      switch (op) {
        case TxnDeleted(:final txnId):
          deletedTxns[txnId] = op.recordedAt;
        case TxnRestored(:final txnId):
          deletedTxns.remove(txnId);
        case PlanFundingSettlementRevoked(:final settlementId):
          revokedSettlements.add(settlementId);
        case PlanBudgetNodeCreated(:final node):
        case PlanBudgetNodeRevised(:final node):
          planHistory[node.id] = node;
        default:
          break;
      }
    }

    final projection = LedgerStateProjection.seed(
      ledger: ledger,
      plans: plans,
      settlements: evidence.decisions
          .whereType<PlanFundingSettlementConfirmed>()
          .map((op) => op.settlement),
      deletedTxns: deletedTxns,
      closedPlanIds: derivePlanBudgetLifecycleView(
        evidence: evidence,
        day: _clock(),
      ).closedNodeIds,
      revokedSettlementIds: revokedSettlements,
      planHistory: planHistory.values,
      appliedOpSeq: 0,
    );

    // 最终 LedgerView 不保留仍然 merged 的原始行；从开头重放流水生命周期
    // 可以确定 deleted / restored / merged / split 的最终状态。
    for (final op in evidence.decisions) {
      switch (op) {
        case TxnDeleted():
        case TxnRestored():
        case TxnMergeConfirmed():
        case TxnMergeSplit():
          projection.apply(op);
        default:
          break;
      }
    }
    projection.metadata = ProjectionMetadata(
      appliedOpSeq: events.length,
      projectionVersion: LedgerStateProjection.projectionVersion,
    );

    _ops = events;
    return projection;
  }
}
