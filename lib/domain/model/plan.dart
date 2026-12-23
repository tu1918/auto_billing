// lib/domain/model/plan.dart
/// 目标的方向：流入 = 攒到，流出 = 花到（上限）。
enum PlanTargetDirection { inflow, outflow }

/// 一期不动流水时的派生归集规则：只展示，不写 op。
enum PlanCollect { none, window, category }

/// 展示阶段，由今天推出；`closed` 来自 `PlanClosed`，`paused` 来自
/// `PlanPaused` —— 暂停只停留住与资金让出，不改期间也不动成员。
enum PlanPhase { upcoming, active, expired, closed, paused }

/// 只作冲突提示的排序参考，不参与任何计算。
enum PlanPriority { low, normal, high }

/// 归属到规划的成员：一次性收支，或整条周期规则。
enum PlanMemberKind { flow, rule }

/// 结束规划时对未结一次性收支的处理。
enum PlanCloseMode { moveOpenMembers, cancelOpenFlows }

/// 专项目标的定义。不绑定任何账户：攒下的钱放在哪里与规划无关。
final class PlanSpec {
  PlanSpec({
    required this.title,
    DateTime? startAt,
    DateTime? endAt,
    this.targetCents,
    this.targetDirection,
    this.sinkingMode = false,
    this.periodicSaveCents,
    this.fundedByBudgetId,
    this.savingPlan = false,
    this.priority = PlanPriority.normal,
    this.collect = PlanCollect.none,
    this.collectCategoryId,
  }) : startAt = _day(startAt),
       endAt = _day(endAt) {
    if (title.trim().isEmpty) throw ArgumentError('计划标题不能为空');
    final start = this.startAt;
    final end = this.endAt;
    if (start != null && end != null && end.isBefore(start)) {
      throw ArgumentError('计划截止日不能早于开始日');
    }
    // 固定每月攒没有目标金额，但仍然属于流入的攒钱型。
    final targetlessSaving =
        targetCents == null &&
        targetDirection == PlanTargetDirection.inflow &&
        periodicSaveCents != null;
    if ((targetCents == null) != (targetDirection == null) &&
        !targetlessSaving) {
      throw ArgumentError('目标金额与方向必须同时出现');
    }
    if (targetCents != null && targetCents! <= 0) {
      throw ArgumentError.value(targetCents, 'targetCents', '目标金额必须大于 0');
    }
    if (periodicSaveCents != null) {
      if (targetDirection != PlanTargetDirection.inflow || end != null) {
        throw ArgumentError('每月计划留存只用于没有截止日的攒钱型规划');
      }
      if (periodicSaveCents! <= 0) {
        throw ArgumentError.value(
          periodicSaveCents,
          'periodicSaveCents',
          '每月计划留存必须大于 0',
        );
      }
    }
    if (accumulates &&
        targetDirection != PlanTargetDirection.inflow &&
        start == null &&
        end == null) {
      throw ArgumentError('提前留存的支出型规划必须有起止日之一作为蓄水截止点');
    }
    if (collect != PlanCollect.none && (start == null || end == null)) {
      throw ArgumentError('派生归集需要规划起止日');
    }
    if (collect == PlanCollect.category &&
        (collectCategoryId == null || collectCategoryId!.trim().isEmpty)) {
      throw ArgumentError('按类目归集必须指定类目');
    }
  }

  final String title;

  /// 规划期首日（自然日）。
  final DateTime? startAt;

  /// 期末日，含当天；空 = 长期。
  final DateTime? endAt;
  final int? targetCents;
  final PlanTargetDirection? targetDirection;

  /// 支出型是否提前从日常预算按月留存；默认按期直付。
  final bool sinkingMode;

  /// 没有截止日的攒钱型：每月计划留存额，用来反推预计达成日。
  final int? periodicSaveCents;

  /// 剩余需日常承担的额度从哪条支出类日常预算让出；空 = 自动选默认总支出预算。
  final String? fundedByBudgetId;

  /// 攒钱计划（含没有目标金额的随意攒 / 无目标固定攒）。
  final bool savingPlan;
  final PlanPriority priority;
  final PlanCollect collect;
  final String? collectCategoryId;

  /// 是否从自由现金池提前留存：攒钱型恒为 true，支出型看 [sinkingMode]。
  bool get accumulates =>
      targetDirection == PlanTargetDirection.inflow || sinkingMode || savingPlan;

  /// 蓄水截止点：攒钱型取末日，提前留存的支出型取首日（没有则取末日）。
  DateTime? get fundingDeadline => targetDirection == PlanTargetDirection.inflow
      ? endAt
      : (startAt ?? endAt);

  Map<String, Object?> toJson() => {
    'title': title,
    if (startAt != null) 'startAt': startAt!.toIso8601String(),
    if (endAt != null) 'endAt': endAt!.toIso8601String(),
    if (targetCents != null) 'targetCents': targetCents,
    if (targetDirection != null) 'targetDirection': targetDirection!.name,
    if (sinkingMode) 'sinkingMode': true,
    if (periodicSaveCents != null) 'periodicSaveCents': periodicSaveCents,
    if (fundedByBudgetId != null) 'fundedByBudgetId': fundedByBudgetId,
    if (savingPlan) 'savingPlan': true,
    if (priority != PlanPriority.normal) 'priority': priority.name,
    if (collect != PlanCollect.none) 'collect': collect.name,
    if (collectCategoryId != null) 'collectCategoryId': collectCategoryId,
  };

  factory PlanSpec.fromJson(Map<String, Object?> json) => PlanSpec(
    title: json['title']! as String,
    startAt: _parseOptionalTime(json['startAt']),
    endAt: _parseOptionalTime(json['endAt']),
    targetCents: json['targetCents'] as int?,
    targetDirection: _enumByName(
      PlanTargetDirection.values,
      json['targetDirection'],
    ),
    sinkingMode: json['sinkingMode'] as bool? ?? false,
    periodicSaveCents: json['periodicSaveCents'] as int?,
    fundedByBudgetId: json['fundedByBudgetId'] as String?,
    savingPlan: json['savingPlan'] as bool? ?? false,
    priority:
        _enumByName(PlanPriority.values, json['priority']) ??
        PlanPriority.normal,
    collect:
        _enumByName(PlanCollect.values, json['collect']) ?? PlanCollect.none,
    collectCategoryId: json['collectCategoryId'] as String?,
  );
}

/// 派生出的规划：最近一次快照加是否已结束。
final class Plan {
  const Plan({
    required this.id,
    required this.spec,
    this.closed = false,
    this.paused = false,
  });

  final String id;
  final PlanSpec spec;
  final bool closed;

  /// 暂停：计划还在，但不再要求留存，也不从日常预算让出。
  final bool paused;

  PlanPhase phaseAt(DateTime today) {
    if (closed) return PlanPhase.closed;
    if (paused) return PlanPhase.paused;
    final day = DateTime(today.year, today.month, today.day);
    final start = spec.startAt;
    if (start != null && day.isBefore(start)) return PlanPhase.upcoming;
    final end = spec.endAt;
    if (end != null && day.isAfter(end)) return PlanPhase.expired;
    return PlanPhase.active;
  }
}

DateTime? _day(DateTime? value) =>
    value == null ? null : DateTime(value.year, value.month, value.day);

DateTime? _parseOptionalTime(Object? value) =>
    value is String ? DateTime.parse(value) : null;

T? _enumByName<T extends Enum>(List<T> values, Object? name) =>
    name is String ? values.asNameMap()[name] : null;
