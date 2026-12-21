import '../model/ledger_view.dart';

/// 报表周期。日 / 周 / 月 / 季 / 年都换算成左闭右开的日期区间。
enum ReportPeriodUnit { day, week, month, quarter, year }

final class ReportPeriod {
  const ReportPeriod({
    required this.unit,
    required this.start,
    required this.end,
  });

  final ReportPeriodUnit unit;

  /// 含。
  final DateTime start;

  /// 不含。
  final DateTime end;

  factory ReportPeriod.covering(DateTime at, ReportPeriodUnit unit) {
    switch (unit) {
      case ReportPeriodUnit.day:
        final start = DateTime(at.year, at.month, at.day);
        return ReportPeriod(
          unit: unit,
          start: start,
          end: start.add(const Duration(days: 1)),
        );
      case ReportPeriodUnit.week:
        final day = DateTime(at.year, at.month, at.day);
        final start = day.subtract(Duration(days: day.weekday - 1));
        return ReportPeriod(
          unit: unit,
          start: start,
          end: start.add(const Duration(days: 7)),
        );
      case ReportPeriodUnit.month:
        final start = DateTime(at.year, at.month, 1);
        return ReportPeriod(
          unit: unit,
          start: start,
          end: DateTime(at.year, at.month + 1, 1),
        );
      case ReportPeriodUnit.quarter:
        final month = ((at.month - 1) ~/ 3) * 3 + 1;
        final start = DateTime(at.year, month, 1);
        return ReportPeriod(
          unit: unit,
          start: start,
          end: DateTime(at.year, month + 3, 1),
        );
      case ReportPeriodUnit.year:
        return ReportPeriod(
          unit: unit,
          start: DateTime(at.year, 1, 1),
          end: DateTime(at.year + 1, 1, 1),
        );
    }
  }

  ReportPeriod shifted(int delta) {
    final start = switch (unit) {
      ReportPeriodUnit.day => this.start.add(Duration(days: delta)),
      ReportPeriodUnit.week => this.start.add(Duration(days: 7 * delta)),
      ReportPeriodUnit.month => DateTime(
        this.start.year,
        this.start.month + delta,
        1,
      ),
      ReportPeriodUnit.quarter => DateTime(
        this.start.year,
        this.start.month + 3 * delta,
        1,
      ),
      ReportPeriodUnit.year => DateTime(this.start.year + delta, 1, 1),
    };
    return ReportPeriod.covering(start, unit);
  }

  bool contains(DateTime at) => !at.isBefore(start) && at.isBefore(end);

  @override
  bool operator ==(Object other) =>
      other is ReportPeriod &&
      other.unit == unit &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(unit, start, end);

  @override
  String toString() => 'ReportPeriod(${unit.name}, $start, $end)';
}

final class ReportCategoryShare {
  const ReportCategoryShare({
    required this.categoryId,
    required this.label,
    required this.cents,
  });

  final String? categoryId;
  final String label;
  final int cents;

  double shareOf(int totalCents) => totalCents == 0 ? 0 : cents / totalCents;
}

final class ReportAccountShare {
  const ReportAccountShare({
    required this.accountId,
    required this.name,
    required this.cents,
  });

  final String accountId;
  final String name;
  final int cents;

  double shareOf(int totalCents) => totalCents == 0 ? 0 : cents / totalCents;
}

final class ReportTrendPoint {
  const ReportTrendPoint({
    required this.period,
    required this.incomeCents,
    required this.expenseCents,
  });

  final ReportPeriod period;
  final int incomeCents;
  final int expenseCents;

  int get balanceCents => incomeCents - expenseCents;
}

/// 账本报表。资金转移、不计收支、垫付原始支出与收回都不进合计：
/// 普通流水通过经济效果取数，非现金损失和退款冲减按确认日期进入报表。
final class LedgerReport {
  const LedgerReport({
    required this.period,
    required this.incomeCents,
    required this.expenseCents,
    required this.yieldCents,
    required this.txnCount,
    required this.categoryShares,
    required this.incomeCategoryShares,
    required this.accountShares,
    required this.trend,
  });

  final ReportPeriod period;
  final int incomeCents;
  final int expenseCents;
  final int yieldCents;
  final int txnCount;

  /// 支出按类目汇总，按金额从高到低排序。
  final List<ReportCategoryShare> categoryShares;

  /// 收入按类目汇总，按金额从高到低排序。
  final List<ReportCategoryShare> incomeCategoryShares;

  final List<ReportAccountShare> accountShares;
  final List<ReportTrendPoint> trend;

  int get balanceCents => incomeCents - expenseCents;
}

LedgerReport buildLedgerReport(
  LedgerView view,
  ReportPeriod period, {
  int trendPoints = 6,
  bool Function(Txn txn)? include,
}) {
  bool included(Txn txn) => include?.call(txn) ?? true;
  final inPeriod = [
    for (final txn in view.txnsOf())
      if (period.contains(txn.occurredAt) && included(txn)) txn,
  ];

  var income = 0;
  var expense = 0;
  var yield = 0;
  var counted = 0;
  final byCategory = <String?, int>{};
  final byIncomeCategory = <String?, int>{};
  final byAccount = <String, int>{};
  for (final txn in inPeriod) {
    final effects = txn.effects;
    if (effects.economicIncomeCents != 0 || effects.economicExpenseCents != 0) {
      counted++;
    }
    final incomeCents = effects.incomeUnder(StatsBasis.economic);
    income += incomeCents;
    if (incomeCents != 0) {
      byIncomeCategory.update(
        txn.categoryId,
        (value) => value + incomeCents,
        ifAbsent: () => incomeCents,
      );
    }
    if (txn.flow == FlowKind.yieldIncome && txn.isEffective) {
      yield += txn.amountCents;
    }
    final expenseCents = effects.expenseUnder(StatsBasis.economic);
    if (expenseCents == 0) continue;
    expense += expenseCents;
    byCategory.update(
      txn.categoryId,
      (value) => value + expenseCents,
      ifAbsent: () => expenseCents,
    );
    if (txn.accountId case final accountId?) {
      byAccount.update(
        accountId,
        (value) => value + expenseCents,
        ifAbsent: () => expenseCents,
      );
    }
  }
  for (final adjustment in view.expenseAdjustments) {
    if (!period.contains(adjustment.occurredAt) ||
        adjustment.amountCents == 0) {
      continue;
    }
    counted++;
    expense += adjustment.amountCents;
    byCategory.update(
      adjustment.categoryId,
      (value) => value + adjustment.amountCents,
      ifAbsent: () => adjustment.amountCents,
    );
  }

  final categoryShares = [
    for (final entry in byCategory.entries)
      ReportCategoryShare(
        categoryId: entry.key,
        label: view.categories.pathOf(entry.key) ?? '未分类',
        cents: entry.value,
      ),
  ]..sort((a, b) => b.cents.compareTo(a.cents));

  final incomeCategoryShares = [
    for (final entry in byIncomeCategory.entries)
      ReportCategoryShare(
        categoryId: entry.key,
        label: view.categories.pathOf(entry.key) ?? '未分类',
        cents: entry.value,
      ),
  ]..sort((a, b) => b.cents.compareTo(a.cents));
  final accountNames = {
    for (final account in view.accounts) account.id: account.displayName,
  };
  final accountShares = [
    for (final entry in byAccount.entries)
      ReportAccountShare(
        accountId: entry.key,
        name: accountNames[entry.key] ?? entry.key.replaceFirst('acct:', ''),
        cents: entry.value,
      ),
  ]..sort((a, b) => b.cents.compareTo(a.cents));

  final trend = <ReportTrendPoint>[];
  // 趋势以区间最后一期为锚点回看；全部时间这类长区间才不会停在最早月份。
  final trendAnchor = ReportPeriod.covering(
    period.end.subtract(const Duration(microseconds: 1)),
    period.unit,
  );
  for (var i = trendPoints - 1; i >= 0; i--) {
    final target = trendAnchor.shifted(-i);
    var periodIncome = 0;
    var periodExpense = 0;
    for (final txn in view.txnsOf()) {
      if (!target.contains(txn.occurredAt) || !included(txn)) continue;
      periodIncome += txn.effects.incomeUnder(StatsBasis.economic);
      periodExpense += txn.effects.expenseUnder(StatsBasis.economic);
    }
    for (final adjustment in view.expenseAdjustments) {
      if (target.contains(adjustment.occurredAt)) {
        periodExpense += adjustment.amountCents;
      }
    }
    trend.add(
      ReportTrendPoint(
        period: target,
        incomeCents: periodIncome,
        expenseCents: periodExpense,
      ),
    );
  }

  return LedgerReport(
    period: period,
    incomeCents: income,
    expenseCents: expense,
    yieldCents: yield,
    txnCount: counted,
    categoryShares: categoryShares,
    incomeCategoryShares: incomeCategoryShares,
    accountShares: accountShares,
    trend: trend,
  );
}
