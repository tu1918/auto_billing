import 'planning.dart';

enum BudgetPeriodUnit { day, week, month, quarter, year }

enum BudgetScope { total, category }

enum BudgetRolloverPolicy { none, carryBalance, carryBoth }

final class BudgetPeriod {
  const BudgetPeriod({required this.start, required this.end});

  final DateTime start;
  final DateTime end;

  bool contains(DateTime at) => !at.isBefore(start) && at.isBefore(end);
}

/// 返回包含 [at] 的周期：从 [anchor] 起按 [interval] × 单位锚点循环推进。
///
/// 预设周期（每日 / 每周 / 每月 / 每年）在创建时已把锚点归一化到日历边界
/// （当日 / 周一 / 1 号 / 1 月 1 日），这里按锚点循环推导与旧行为一致；
/// 自定义周期保留用户锚点日，例如每月从 25 号到下月 24 号。
/// 不允许向更早的周期倒推生成预算。
BudgetPeriod budgetPeriodContaining(
  DateTime anchor,
  BudgetPeriodUnit unit,
  DateTime at, {
  int interval = 1,
}) {
  if (interval < 1) {
    throw ArgumentError.value(interval, 'interval', '周期间隔必须不小于 1');
  }
  final anchorStart = DateTime(anchor.year, anchor.month, anchor.day);
  final target = DateTime(at.year, at.month, at.day);
  if (target.isBefore(anchorStart)) {
    throw ArgumentError('预算日期不能早于开始日期');
  }

  var index = switch (unit) {
    BudgetPeriodUnit.day => target.difference(anchorStart).inDays ~/ interval,
    BudgetPeriodUnit.week =>
      target.difference(anchorStart).inDays ~/ (interval * 7),
    BudgetPeriodUnit.month => _monthsBetween(anchorStart, target) ~/ interval,
    BudgetPeriodUnit.quarter =>
      _monthsBetween(anchorStart, target) ~/ (interval * 3),
    BudgetPeriodUnit.year => (target.year - anchorStart.year) ~/ interval,
  };
  // 钳制月份日（29–31 落短月）或跨边界时校正到真正的周期下标。
  var start = _shiftAnchor(anchorStart, unit, interval, index);
  while (start.isAfter(target)) {
    index--;
    start = _shiftAnchor(anchorStart, unit, interval, index);
  }
  var end = _shiftAnchor(anchorStart, unit, interval, index + 1);
  while (!end.isAfter(target)) {
    index++;
    start = end;
    end = _shiftAnchor(anchorStart, unit, interval, index + 1);
  }
  return BudgetPeriod(start: start, end: end);
}

/// 预设周期（间隔为 1）的日历归一化锚点：当日 / 周一 / 1 号 / 1 月 1 日。
/// 自定义周期不在创建时归一化，保留用户锚点日。
DateTime budgetPlanAnchor(BudgetPeriodUnit unit, DateTime at) {
  final date = DateTime(at.year, at.month, at.day);
  return switch (unit) {
    BudgetPeriodUnit.day => date,
    BudgetPeriodUnit.week => _weekStart(date),
    BudgetPeriodUnit.month => DateTime(date.year, date.month),
    BudgetPeriodUnit.quarter => DateTime(
      date.year,
      ((date.month - 1) ~/ 3) * 3 + 1,
    ),
    BudgetPeriodUnit.year => DateTime(date.year),
  };
}

DateTime _weekStart(DateTime date) =>
    DateTime(date.year, date.month, date.day - date.weekday + 1);

int _monthsBetween(DateTime from, DateTime to) =>
    (to.year * 12 + to.month - 1) - (from.year * 12 + from.month - 1);

DateTime _shiftAnchor(
  DateTime anchor,
  BudgetPeriodUnit unit,
  int interval,
  int index,
) {
  final steps = interval * index;
  return switch (unit) {
    BudgetPeriodUnit.day => DateTime(
      anchor.year,
      anchor.month,
      anchor.day + steps,
    ),
    BudgetPeriodUnit.week => DateTime(
      anchor.year,
      anchor.month,
      anchor.day + steps * 7,
    ),
    BudgetPeriodUnit.month => _addMonths(anchor, steps),
    BudgetPeriodUnit.quarter => _addMonths(anchor, steps * 3),
    BudgetPeriodUnit.year => _clampDay(
      anchor.year + steps,
      anchor.month,
      anchor.day,
    ),
  };
}

DateTime _addMonths(DateTime from, int months) {
  final total = from.month - 1 + months;
  final year = from.year + total ~/ 12;
  final month = total % 12 + 1;
  return _clampDay(year, month, from.day);
}

/// 29–31 日遇到较短月份时落到当月最后一天。
DateTime _clampDay(int year, int month, int day) {
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day > lastDay ? lastDay : day);
}

final class BudgetPlanVersion {
  BudgetPlanVersion({
    required this.effectiveFrom,
    required this.direction,
    required this.scope,
    required this.allocatedCents,
    this.floorCents,
    this.categoryId,
    this.rolloverPolicy = BudgetRolloverPolicy.none,
    this.endDate,
    this.dailyPacingEnabled = true,
    this.dailyPaceCents,
  }) {
    if (allocatedCents < 0) {
      throw ArgumentError.value(allocatedCents, 'allocatedCents', '预算不能为负');
    }
    final floor = floorCents;
    if (floor != null && (floor < 0 || floor > allocatedCents)) {
      throw ArgumentError.value(
        floor,
        'floorCents',
        '预算下限必须在 0 与上限之间',
      );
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
    if (dailyPaceCents != null && dailyPaceCents! <= 0) {
      throw ArgumentError.value(
        dailyPaceCents,
        'dailyPaceCents',
        '目标日均节奏必须大于 0',
      );
    }
  }

  final DateTime effectiveFrom;
  final PlanDirection direction;
  final BudgetScope scope;
  final int allocatedCents;

  /// 硬占位下限：规划里当作必花的额度。为空表示只有一个数字，
  /// 整笔 [allocatedCents] 都按硬占位处理。
  final int? floorCents;
  final String? categoryId;
  final BudgetRolloverPolicy rolloverPolicy;
  final DateTime? endDate;

  /// 是否展示期内动态日均；仅支出类生效。
  final bool dailyPacingEnabled;

  /// 目标日均节奏；null = 不启用节奏模式，退回动态均摊。
  /// 仅支出类预算生效，且与 [dailyPacingEnabled] 一起构成「按节奏管理」。
  final int? dailyPaceCents;

  Map<String, Object?> toJson() => {
    'effectiveFrom': effectiveFrom.toIso8601String(),
    'direction': direction.name,
    'scope': scope.name,
    'allocatedCents': allocatedCents,
    if (floorCents != null) 'floorCents': floorCents,
    if (categoryId != null) 'categoryId': categoryId,
    'rolloverPolicy': rolloverPolicy.name,
    if (endDate != null) 'endDate': endDate!.toIso8601String(),
    if (!dailyPacingEnabled) 'dailyPacingEnabled': false,
    if (dailyPaceCents != null) 'dailyPaceCents': dailyPaceCents,
  };

  factory BudgetPlanVersion.fromJson(Map<String, Object?> json) =>
      BudgetPlanVersion(
        effectiveFrom: DateTime.parse(json['effectiveFrom']! as String),
        direction: PlanDirection.values.byName(json['direction']! as String),
        scope: BudgetScope.values.byName(json['scope']! as String),
        allocatedCents: json['allocatedCents']! as int,
        floorCents: json['floorCents'] as int?,
        categoryId: json['categoryId'] as String?,
        rolloverPolicy:
            BudgetRolloverPolicy.values.asNameMap()[json['rolloverPolicy']] ??
            BudgetRolloverPolicy.none,
        endDate: _parseOptionalTime(json['endDate']),
        dailyPacingEnabled: json['dailyPacingEnabled'] as bool? ?? true,
        dailyPaceCents: json['dailyPaceCents'] as int?,
      );
}

final class BudgetPlan {
  BudgetPlan({
    required this.id,
    required this.period,
    required this.anchorDate,
    required List<BudgetPlanVersion> versions,
    this.periodInterval = 1,
    this.stoppedFrom,
  }) : versions = List.unmodifiable(
         [...versions]
           ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom)),
       ) {
    if (versions.isEmpty) throw ArgumentError('预算计划没有版本');
    if (periodInterval < 1) {
      throw ArgumentError.value(
        periodInterval,
        'periodInterval',
        '周期间隔必须不小于 1',
      );
    }
  }

  final String id;
  final BudgetPeriodUnit period;
  final DateTime anchorDate;

  /// 每 [periodInterval] 个 [period] 单位一个周期；1 表示预设周期。
  final int periodInterval;
  final List<BudgetPlanVersion> versions;
  final DateTime? stoppedFrom;

  BudgetPlanVersion versionAt(DateTime at) => versions.lastWhere(
    (version) => !version.effectiveFrom.isAfter(at),
    orElse: () => versions.first,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'period': period.name,
    'periodInterval': periodInterval,
    'anchorDate': anchorDate.toIso8601String(),
    'versions': versions.map((version) => version.toJson()).toList(),
    if (stoppedFrom != null) 'stoppedFrom': stoppedFrom!.toIso8601String(),
  };

  factory BudgetPlan.fromJson(Map<String, Object?> json) => BudgetPlan(
    id: json['id']! as String,
    period: BudgetPeriodUnit.values.byName(json['period']! as String),
    periodInterval: json['periodInterval'] as int? ?? 1,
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
