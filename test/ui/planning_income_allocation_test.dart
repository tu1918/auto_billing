import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/spending_plan_view.dart';
import 'package:flowledger/ui/planning/allocation_groups.dart';


SpendingPlanInstance _instance({
  required String id,
  required SpendingNodeItemKind kind,
  required int cents,
  bool isBudget = false,
  bool isDebt = false,
  bool isDraft = false,
  bool isReceivable = false,
}) => SpendingPlanInstance(
  id: id,
  day: DateTime(2026, 12, 10),
  title: id,
  cents: cents,
  baseCents: cents,
  kind: kind,
  isBudget: isBudget,
  isDebt: isDebt,
  isDraft: isDraft,
  isOverridden: false,
  isReceivable: isReceivable,
);

void main() {
  test('AG-01 收入预期与待回笼分开，待回笼不计入确定性收入', () {
    final groups = AllocationGroups.fromInstances([
      _instance(id: '工资', kind: SpendingNodeItemKind.income, cents: 1000000),
      _instance(
        id: '报销回款',
        kind: SpendingNodeItemKind.income,
        cents: 100000,
        isReceivable: true,
      ),
    ]);

    expect(groups.expectedIncomeCents, 1000000);
    expect(groups.receivableCents, 100000);
    expect(groups.allocationCents, 0);
  });

  test('AG-02 分配计划 = 攒钱留存 + 债务应还 + 开支预算；草稿不计入', () {
    final groups = AllocationGroups.fromInstances([
      _instance(id: '攒钱', kind: SpendingNodeItemKind.saving, cents: -50000),
      _instance(
        id: '待还',
        kind: SpendingNodeItemKind.expense,
        cents: -20000,
        isDebt: true,
      ),
      _instance(
        id: '预算',
        kind: SpendingNodeItemKind.expense,
        cents: -30000,
        isBudget: true,
      ),
      _instance(
        id: '想做的支出',
        kind: SpendingNodeItemKind.expense,
        cents: -80000,
        isDraft: true,
      ),
    ]);

    expect(groups.savingCents, 50000);
    expect(groups.debtCents, 20000);
    expect(groups.budgetCents, 30000);
    expect(groups.allocationCents, 100000);
    expect(groups.savings.length + groups.debts.length + groups.budgets.length, 3);
  });
}
