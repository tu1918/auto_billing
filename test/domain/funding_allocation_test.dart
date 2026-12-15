import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/funding_allocation_effects.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';

void main() {
  final allocation = FundingAllocation(
    id: 'a1',
    demandId: 'p1',
    source: const SpendingAllowanceSource('budget-food'),
    amountCents: 30000,
    startsOn: DateTime(2026, 12),
    endsOn: DateTime(2027, 1),
  );

  test('资金安排序列化保留预算来源和排除式区间', () {
    final restored = FundingAllocation.fromJson(allocation.toJson());

    expect(restored.source, isA<SpendingAllowanceSource>());
    expect(
      (restored.source as SpendingAllowanceSource).budgetPlanId,
      'budget-food',
    );
    expect(restored.amountCents, 30000);
    expect(restored.endsOn, DateTime(2027));
  });

  test('资金安排金额必须为正且区间必须非空', () {
    expect(
      () => FundingAllocation(
        id: 'a',
        demandId: 'p',
        source: const FreeFundsSource(),
        amountCents: 0,
        startsOn: DateTime(2026),
        endsOn: DateTime(2027),
      ),
      throwsArgumentError,
    );
    expect(
      () => FundingAllocation(
        id: 'a',
        demandId: 'p',
        source: const FreeFundsSource(),
        amountCents: 1,
        startsOn: DateTime(2026),
        endsOn: DateTime(2026),
      ),
      throwsArgumentError,
    );
  });

  test('收回只从生效日起停止资金安排', () {
    final active = effectiveFundingAllocationsAt([
      AllocationState(
        allocation: allocation,
        revokedFrom: DateTime(2026, 12, 15),
      ),
    ], DateTime(2026, 12, 14));
    final revoked = effectiveFundingAllocationsAt([
      AllocationState(
        allocation: allocation,
        revokedFrom: DateTime(2026, 12, 15),
      ),
    ], DateTime(2026, 12, 15));

    expect(active, hasLength(1));
    expect(revoked, isEmpty);
  });
}
