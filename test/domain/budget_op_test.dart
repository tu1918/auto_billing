import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

void main() {
  test('BO-01 预算创建、修订和关闭 op JSON 往返', () {
    final version = BudgetPlanVersion(
      effectiveFrom: DateTime(2026, 11, 1),
      direction: PlanDirection.outflow,
      scope: BudgetScope.total,
      allocatedCents: 500000,
    );
    final ops = <Op>[
      BudgetPlanCreated(
        id: 'op-created',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 1),
        planId: 'budget',
        period: BudgetPeriodUnit.month,
        anchorDate: DateTime(2026, 11, 1),
        version: version,
      ),
      BudgetPlanRevised(
        id: 'op-revised',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 10),
        planId: 'budget',
        version: BudgetPlanVersion(
          effectiveFrom: DateTime(2026, 12, 1),
          direction: PlanDirection.outflow,
          scope: BudgetScope.total,
          allocatedCents: 550000,
        ),
      ),
      BudgetPlanClosed(
        id: 'op-closed',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 12, 5),
        planId: 'budget',
        effectiveFrom: DateTime(2026, 12, 5),
      ),
    ];

    for (final op in ops) {
      final decoded = Op.fromJson(
        jsonDecode(jsonEncode(op.toJson())) as Map<String, Object?>,
      );
      expect(decoded.kind, op.kind);
    }
    expect(ops[0].kind, OpKind.budgetPlanCreated);
    expect(ops[1].kind, OpKind.budgetPlanRevised);
    expect(ops[2].kind, OpKind.budgetPlanClosed);
  });
}
