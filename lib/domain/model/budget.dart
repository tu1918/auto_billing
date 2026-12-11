import 'planning.dart';

enum BudgetPeriodUnit { day, week, month, year }

enum BudgetScope { total, category }

enum BudgetRolloverPolicy { none, carryBalance }

final class BudgetPeriod {
  const BudgetPeriod({required this.start, required this.end});

  final DateTime start;
  final DateTime end;

  bool contains(DateTime at) => !at.isBefore(start) && at.isBefore(end);
}

/// 返回包含 [at] 的日历周期。预算计划从 [anchor] 所在周期开始，
/// 不允许向更早的周期倒推生成预算。
BudgetPeriod budgetPeriodContaining(
  DateTime anchor,
  BudgetPeriodUnit unit,
  DateTime at,
) {
  final anchorStart = budgetPlanAnchor(unit, anchor);
  final target = DateTime(at.year, at.month, at.day);
  if (target.isBefore(anchorStart)) {
    throw ArgumentError('预算日期不能早于开始日期');
  }

  final start = switch (unit) {
    BudgetPeriodUnit.day => target,
    BudgetPeriodUnit.week => _weekStart(target),
    BudgetPeriodUnit.month => DateTime(target.year, target.month),
    BudgetPeriodUnit.year => DateTime(target.year),
  };
  final end = switch (unit) {
    BudgetPeriodUnit.day => DateTime(start.year, start.month, start.day + 1),
    BudgetPeriodUnit.week => DateTime(start.year, start.month, start.day + 7),
    BudgetPeriodUnit.month => DateTime(start.year, start.month + 1),
    BudgetPeriodUnit.year => DateTime(start.year + 1),
  };
  return BudgetPeriod(start: start, end: end);
}

DateTime budgetPlanAnchor(BudgetPeriodUnit unit, DateTime at) {
  final date = DateTime(at.year, at.month, at.day);
  return switch (unit) {
    BudgetPeriodUnit.day => date,
    BudgetPeriodUnit.week => _weekStart(date),
    BudgetPeriodUnit.month => DateTime(date.year, date.month),
    BudgetPeriodUnit.year => DateTime(date.year),
  };
}

DateTime _weekStart(DateTime date) =>
    DateTime(date.year, date.month, date.day - date.weekday + 1);

final class BudgetPlanVersion {
  BudgetPlanVersion({
    required this.effectiveFrom,
    required this.direction,
    required this.scope,
    required this.allocatedCents,
    this.categoryId,
    this.rolloverPolicy = BudgetRolloverPolicy.none,
    this.endDate,
  }) {
    if (allocatedCents < 0) {
      throw ArgumentError.value(allocatedCents, 'allocatedCents', '预算不能为负');
    }
    if (scope == BudgetScope.category &&
        (categoryId == null || categoryId!.trim().isEmpty)) {
      throw ArgumentError('类目预算必须指定类目');
    }
    if (scope == BudgetScope.total && categoryId != null) {
      throw ArgumentError('总预算不能指定类目');
    }
    if (endDate != null && endDate!.isBefore(effectiveFrom)) {
      throw ArgumentError('预算结束日不能早于生效日');
    }
  }

  final DateTime effectiveFrom;
  final PlanDirection direction;
  final BudgetScope scope;
  final int allocatedCents;
  final String? categoryId;
  final BudgetRolloverPolicy rolloverPolicy;
  final DateTime? endDate;

  Map<String, Object?> toJson() => {
    'effectiveFrom': effectiveFrom.toIso8601String(),
    'direction': direction.name,
    'scope': scope.name,
    'allocatedCents': allocatedCents,
    if (categoryId != null) 'categoryId': categoryId,
    'rolloverPolicy': rolloverPolicy.name,
    if (endDate != null) 'endDate': endDate!.toIso8601String(),
  };

  factory BudgetPlanVersion.fromJson(Map<String, Object?> json) =>
      BudgetPlanVersion(
        effectiveFrom: DateTime.parse(json['effectiveFrom']! as String),
        direction: PlanDirection.values.byName(json['direction']! as String),
        scope: BudgetScope.values.byName(json['scope']! as String),
        allocatedCents: json['allocatedCents']! as int,
        categoryId: json['categoryId'] as String?,
        rolloverPolicy:
            BudgetRolloverPolicy.values.asNameMap()[json['rolloverPolicy']] ??
            BudgetRolloverPolicy.none,
        endDate: _parseOptionalTime(json['endDate']),
      );
}

final class BudgetPlan {
  BudgetPlan({
    required this.id,
    required this.period,
    required this.anchorDate,
    required List<BudgetPlanVersion> versions,
    this.stoppedFrom,
  }) : versions = List.unmodifiable(
         [...versions]
           ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom)),
       ) {
    if (versions.isEmpty) throw ArgumentError('预算计划没有版本');
  }

  final String id;
  final BudgetPeriodUnit period;
  final DateTime anchorDate;
  final List<BudgetPlanVersion> versions;
  final DateTime? stoppedFrom;

  BudgetPlanVersion versionAt(DateTime at) => versions.lastWhere(
    (version) => !version.effectiveFrom.isAfter(at),
    orElse: () => versions.first,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'period': period.name,
    'anchorDate': anchorDate.toIso8601String(),
    'versions': versions.map((version) => version.toJson()).toList(),
    if (stoppedFrom != null) 'stoppedFrom': stoppedFrom!.toIso8601String(),
  };

  factory BudgetPlan.fromJson(Map<String, Object?> json) => BudgetPlan(
    id: json['id']! as String,
    period: BudgetPeriodUnit.values.byName(json['period']! as String),
    anchorDate: DateTime.parse(json['anchorDate']! as String),
    versions: [
      for (final raw in json['versions']! as List<Object?>)
        BudgetPlanVersion.fromJson(raw! as Map<String, Object?>),
    ],
    stoppedFrom: _parseOptionalTime(json['stoppedFrom']),
  );
}

DateTime? _parseOptionalTime(Object? value) =>
    value is String ? DateTime.parse(value) : null;
