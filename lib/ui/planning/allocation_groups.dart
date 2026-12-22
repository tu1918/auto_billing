import '../../domain/model/spending_plan_view.dart';

/// 规划页「收入预期 / 分配计划」两个视角的区间分组（只读、纯函数）。
///
/// 口径（见 docs/superpowers/specs/2026-12-22-income-allocation-lens-design.md）：
/// - 收入预期：确定性收入（工资等）与待回笼（债权 / 应收）分开；
///   待回笼只在到账日进现金流入，不计入本期确定性收入。
/// - 分配计划：攒钱留存、债务应还、开支预算三组。
/// - 「想做的支出」草稿只影响可分配主数，不计入分配小计。
final class AllocationGroups {
  const AllocationGroups({
    required this.expectedIncomes,
    required this.receivables,
    required this.savings,
    required this.debts,
    required this.budgets,
  });

  factory AllocationGroups.fromInstances(
    Iterable<SpendingPlanInstance> instances,
  ) {
    final expectedIncomes = <SpendingPlanInstance>[];
    final receivables = <SpendingPlanInstance>[];
    final savings = <SpendingPlanInstance>[];
    final debts = <SpendingPlanInstance>[];
    final budgets = <SpendingPlanInstance>[];
    for (final instance in instances) {
      if (instance.isDraft) continue;
      if (instance.isBudget) {
        budgets.add(instance);
      } else if (instance.isDebt) {
        debts.add(instance);
      } else if (instance.kind == SpendingNodeItemKind.saving) {
        savings.add(instance);
      } else if (instance.isExpectedIncome) {
        expectedIncomes.add(instance);
      } else if (instance.isReceivable) {
        receivables.add(instance);
      }
    }
    return AllocationGroups(
      expectedIncomes: List.unmodifiable(expectedIncomes),
      receivables: List.unmodifiable(receivables),
      savings: List.unmodifiable(savings),
      debts: List.unmodifiable(debts),
      budgets: List.unmodifiable(budgets),
    );
  }

  static const empty = AllocationGroups(
    expectedIncomes: [],
    receivables: [],
    savings: [],
    debts: [],
    budgets: [],
  );

  /// 确定性收入：工资等。
  final List<SpendingPlanInstance> expectedIncomes;

  /// 待回笼：应收 / 债权（未完成报销等），不属于本期确定性收入。
  final List<SpendingPlanInstance> receivables;

  /// 攒钱计划的本期留存。
  final List<SpendingPlanInstance> savings;

  /// 债务应还（待还 / 借入）。
  final List<SpendingPlanInstance> debts;

  /// 开支预算占位。
  final List<SpendingPlanInstance> budgets;

  int get expectedIncomeCents => _sum(expectedIncomes);
  int get receivableCents => _sum(receivables);
  int get savingCents => _sum(savings);
  int get debtCents => _sum(debts);
  int get budgetCents => _sum(budgets);

  /// 分配计划合计 = 攒钱留存 + 债务应还 + 开支预算。
  int get allocationCents => savingCents + debtCents + budgetCents;

  bool get hasIncome => expectedIncomes.isNotEmpty || receivables.isNotEmpty;
  bool get hasAllocation =>
      savings.isNotEmpty || debts.isNotEmpty || budgets.isNotEmpty;

  static int _sum(List<SpendingPlanInstance> items) =>
      items.fold(0, (total, item) => total + item.cents.abs());
}