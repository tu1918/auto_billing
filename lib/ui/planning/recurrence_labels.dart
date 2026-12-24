import '../../domain/model/plan_recurrence.dart';

String _periodUnitLabel(PlanRecurrenceUnit unit) => switch (unit) {
  PlanRecurrenceUnit.day => '天',
  PlanRecurrenceUnit.week => '周',
  PlanRecurrenceUnit.month => '个月',
  PlanRecurrenceUnit.quarter => '个季度',
  PlanRecurrenceUnit.year => '年',
};
/// 周期频率文案（例如「每月 16 日」），不带结束说明；详情页把结束时间单独放一行。
String recurrenceFrequencyLabel(PlanRecurrenceRule rule) {
  final single = switch (rule.unit) {
    PlanRecurrenceUnit.day => '每天',
    PlanRecurrenceUnit.week => '每周',
    PlanRecurrenceUnit.month => '每月',
    PlanRecurrenceUnit.quarter => '每季度',
    PlanRecurrenceUnit.year => '每年',
  };
  final base = rule.interval == 1
      ? single
      : '每 ${rule.interval} ${_periodUnitLabel(rule.unit)}';
  // 月度报「日」就够：「每月 21 日」比「每月 · 12 月 21 日」短一截，
  // 和右侧金额挤在一行时不会被折成两行。
  final date = rule.unit == PlanRecurrenceUnit.month
      ? '${rule.anchorDate.day} 日'
      : '${rule.anchorDate.month} 月 ${rule.anchorDate.day} 日';
  return '$base $date';
}

/// 一条周期规则的摘要，例如「每月 16 日」；周期管理与计划管理共用同一份文案。
String recurrenceLabel(PlanRecurrenceRule rule) {
  final base = recurrenceFrequencyLabel(rule);
  return rule.endingOn == null
      ? base
      : '$base 起 · ${rule.endingOn!.year}-${rule.endingOn!.month}-${rule.endingOn!.day} 止';
}
