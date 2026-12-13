// lib/domain/plan_effects.dart
import 'model/budget.dart';
import 'model/plan.dart';
import 'model/planning.dart';

/// 一笔期次按统计口径拆出的金额，互不重叠：
/// 收支进收支，转移单列，归还只把利息并入收支、本金单列。
final class PlanFlowEffects {
  const PlanFlowEffects({
    this.incomeCents = 0,
    this.expenseCents = 0,
    this.transferCents = 0,
    this.repaymentCents = 0,
  });

  final int incomeCents;
  final int expenseCents;
  final int transferCents;
  final int repaymentCents;
}

PlanFlowEffects plannedFlowEffects(PlannedFlowSpec spec, int remainingCents) {
  final principal = spec.kind.isAdvance
      ? spec.principalOf(remainingCents)
      : remainingCents;
  final interest = remainingCents - principal;
  return switch (spec.kind) {
    PlanKind.expense => PlanFlowEffects(expenseCents: remainingCents),
    PlanKind.income => PlanFlowEffects(incomeCents: remainingCents),
    PlanKind.transfer => PlanFlowEffects(transferCents: remainingCents),
    PlanKind.receivable => PlanFlowEffects(
      incomeCents: interest,
      repaymentCents: principal,
    ),
    PlanKind.payable => PlanFlowEffects(
      expenseCents: interest,
      repaymentCents: principal,
    ),
  };
}

/// 同一笔期次在「规划自己的账」里的现金流：支出、应付计流出，收入、应收计入；
/// 转移在支出型规划按转出腿计，在攒钱型只是物理调仓，不计。
final class PlanCashEffects {
  const PlanCashEffects({this.inCents = 0, this.outCents = 0});

  final int inCents;
  final int outCents;
}

PlanCashEffects planCashEffects({
  required PlanTargetDirection? targetDirection,
  required PlanKind kind,
  required int cents,
}) => switch (kind) {
  PlanKind.expense || PlanKind.payable => PlanCashEffects(outCents: cents),
  PlanKind.income || PlanKind.receivable => PlanCashEffects(inCents: cents),
  PlanKind.transfer =>
    targetDirection == PlanTargetDirection.inflow
        ? const PlanCashEffects()
        : PlanCashEffects(outCents: cents),
};

/// 月留存额折算到预算周期，向下取整。
int scaleMonthlyToPeriod(
  int monthlyCents,
  BudgetPeriodUnit period,
  int interval,
) {
  final perPeriod = switch (period) {
    BudgetPeriodUnit.month => monthlyCents,
    BudgetPeriodUnit.quarter => monthlyCents * 3,
    BudgetPeriodUnit.year => monthlyCents * 12,
    BudgetPeriodUnit.week => monthlyCents * 7 ~/ 30,
    BudgetPeriodUnit.day => monthlyCents ~/ 30,
  };
  return perPeriod * interval;
}

int ceilDiv(int value, int divisor) =>
    value <= 0 ? 0 : (value + divisor - 1) ~/ divisor;

DateTime addClampedMonths(DateTime from, int months) {
  final total = from.month - 1 + months;
  final year = from.year + total ~/ 12;
  final month = total % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, from.day > lastDay ? lastDay : from.day);
}

/// 从 [from] 到 [to] 的月数，向上取整；不足一个月或已逾期按 1 期。
int ceilMonthsBetween(DateTime from, DateTime to) {
  if (!to.isAfter(from)) return 1;
  var whole = (to.year - from.year) * 12 + to.month - from.month;
  if (to.day < from.day) whole -= 1;
  return addClampedMonths(from, whole).isBefore(to) ? whole + 1 : whole;
}
