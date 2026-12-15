import '../../domain/derive_budget.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/funding_allocation.dart';
import '../../domain/model/op.dart';
import '../../domain/model/planning.dart';
import '../session/ledger_session.dart';

/// 创建和收回明确的资金安排。它不推算目标应该占用多少钱，也不修改账户。
final class FundingAllocationUseCase {
  const FundingAllocationUseCase({required this.session});

  final LedgerSession session;

  Future<String> allocate({
    required String demandId,
    required FundingSource source,
    required int amountCents,
    required DateTime startsOn,
    required DateTime endsOn,
  }) async {
    if (session.planning.planById(demandId) == null) {
      throw ArgumentError.value(demandId, 'demandId', '目标不存在');
    }
    _validateSource(source);
    FundingAllocation? allocation;
    await session.run((tx) async {
      tx.append((id, now) {
        allocation = FundingAllocation(
          id: id,
          demandId: demandId,
          source: source,
          amountCents: amountCents,
          startsOn: startsOn,
          endsOn: endsOn,
        );
        return FundingAllocationCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          allocation: allocation!,
        );
      });
    });
    return allocation!.id;
  }

  Future<void> revoke(
    String allocationId, {
    required DateTime effectiveFrom,
  }) async {
    final state = session.fundingAllocationStates
        .where((state) => state.allocation.id == allocationId)
        .firstOrNull;
    if (state == null) throw ArgumentError.value(allocationId, 'allocationId');
    if (state.revokedFrom != null) throw StateError('这笔资金安排已经收回');
    if (effectiveFrom.isBefore(state.allocation.startsOn)) {
      throw ArgumentError('不得早于安排开始日收回');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FundingAllocationRevoked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          allocationId: allocationId,
          effectiveFrom: effectiveFrom,
        ),
      );
    });
  }

  void _validateSource(FundingSource source) {
    switch (source) {
      case SpendingAllowanceSource(:final budgetPlanId):
        BudgetPlan? plan;
        for (final candidate in extractBudgetPlans(session.evidence)) {
          if (candidate.id == budgetPlanId) plan = candidate;
        }
        if (plan == null) {
          throw ArgumentError.value(budgetPlanId, 'budgetPlanId', '预算不存在');
        }
        if (plan.versions.last.direction != PlanDirection.outflow) {
          throw ArgumentError('只能从支出预算中安排消费额度');
        }
      case FreeFundsSource():
        break;
      case ExpectedIncomeSource(:final flowId):
        final flow = session.planning.flows
            .where((flow) => flow.spec.id == flowId)
            .firstOrNull;
        if (flow == null ||
            (flow.spec.kind != PlanKind.income &&
                flow.spec.kind != PlanKind.receivable)) {
          throw ArgumentError.value(flowId, 'flowId', '收入计划不存在');
        }
    }
  }
}
