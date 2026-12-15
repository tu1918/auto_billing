import 'model/funding_allocation.dart';
import 'model/op.dart';

/// 一项安排在证据中的当前状态；真正停止的日期由收回 op 给出。
final class AllocationState {
  const AllocationState({required this.allocation, this.revokedFrom});

  final FundingAllocation allocation;
  final DateTime? revokedFrom;
}

List<AllocationState> extractFundingAllocationStates(List<Op> ops) {
  final order = <String>[];
  final allocations = <String, FundingAllocation>{};
  final revoked = <String, DateTime>{};
  for (final op in ops) {
    switch (op) {
      case FundingAllocationCreated(:final allocation):
        if (!allocations.containsKey(allocation.id)) order.add(allocation.id);
        allocations[allocation.id] = allocation;
      case FundingAllocationRevoked(:final allocationId, :final effectiveFrom):
        revoked.putIfAbsent(
          allocationId,
          () => DateTime(
            effectiveFrom.year,
            effectiveFrom.month,
            effectiveFrom.day,
          ),
        );
      default:
        break;
    }
  }
  return [
    for (final id in order)
      if (allocations[id] case final allocation?)
        AllocationState(allocation: allocation, revokedFrom: revoked[id]),
  ];
}

List<FundingAllocation> effectiveFundingAllocationsAt(
  Iterable<AllocationState> states,
  DateTime at,
) {
  final day = DateTime(at.year, at.month, at.day);
  return [
    for (final state in states)
      if (!day.isBefore(state.allocation.startsOn) &&
          day.isBefore(state.allocation.endsOn) &&
          (state.revokedFrom == null || day.isBefore(state.revokedFrom!)))
        state.allocation,
  ];
}
