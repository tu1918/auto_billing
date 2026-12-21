import 'model/plan_budget.dart';
import 'model/plan_recurrence.dart';

final class PlanRecurrenceSlot {
  const PlanRecurrenceSlot({
    required this.index,
    required this.key,
    required this.period,
  });

  final int index;
  final String key;
  final PlanBudgetPeriod period;
}

/// 按固定的周期锚点枚举截至 [throughDay] 开始的期次。
///
/// 月度和年度周期始终从原锚点计算并钳制日期，不会因为二月变短而永久改变
/// 后续月份的日期。
List<PlanRecurrenceSlot> planRecurrenceSlots(
  PlanRecurrenceRule rule,
  DateTime throughDay,
) {
  final through = planBudgetDay(throughDay);
  final anchor = planBudgetDay(rule.anchorDate);
  final endingOn = rule.endingOn == null ? null : planBudgetDay(rule.endingOn!);
  final hardLimit = rule.maxOccurrences ?? 1000000;
  final slots = <PlanRecurrenceSlot>[];
  for (var index = 0; index < hardLimit; index++) {
    final period = _periodAt(anchor, rule.unit, rule.interval, index);
    if (period.start.isAfter(through)) break;
    if (endingOn != null && period.start.isAfter(endingOn)) break;
    if (rule.maxOccurrences != null && index >= rule.maxOccurrences!) break;
    slots.add(
      PlanRecurrenceSlot(
        index: index,
        key: '${rule.id}:${period.start.toIso8601String().substring(0, 10)}',
        period: period,
      ),
    );
  }
  return slots;
}

/// 排在 [afterDay] 之后的第一个期次开始日；没有后续期次时返回空。
///
/// 这里只回答时间表问题，不关心规则是否已停止；调用方结合停止日期判断
/// 这一期是否仍会生成。
DateTime? nextPlanRecurrenceStart(PlanRecurrenceRule rule, DateTime afterDay) {
  final after = planBudgetDay(afterDay);
  final anchor = planBudgetDay(rule.anchorDate);
  final endingOn = rule.endingOn == null ? null : planBudgetDay(rule.endingOn!);
  final hardLimit = rule.maxOccurrences ?? 1000000;
  for (var index = 0; index < hardLimit; index++) {
    final period = _periodAt(anchor, rule.unit, rule.interval, index);
    if (endingOn != null && period.start.isAfter(endingOn)) return null;
    if (rule.maxOccurrences != null && index >= rule.maxOccurrences!) {
      return null;
    }
    if (period.start.isAfter(after)) return period.start;
  }
  return null;
}

PlanBudgetPeriod _periodAt(
  DateTime anchor,
  PlanRecurrenceUnit unit,
  int interval,
  int index,
) {
  final start = switch (unit) {
    PlanRecurrenceUnit.day => DateTime(
      anchor.year,
      anchor.month,
      anchor.day + index * interval,
    ),
    PlanRecurrenceUnit.week => DateTime(
      anchor.year,
      anchor.month,
      anchor.day + index * interval * 7,
    ),
    PlanRecurrenceUnit.month => _addMonths(anchor, index * interval),
    PlanRecurrenceUnit.quarter => _addMonths(anchor, index * interval * 3),
    PlanRecurrenceUnit.year => _addMonths(anchor, index * interval * 12),
  };
  final end = switch (unit) {
    PlanRecurrenceUnit.day => start,
    PlanRecurrenceUnit.week => DateTime(start.year, start.month, start.day + 6),
    PlanRecurrenceUnit.month => _dayBefore(
      _addMonths(anchor, (index + 1) * interval),
    ),
    PlanRecurrenceUnit.quarter => _dayBefore(
      _addMonths(anchor, (index + 1) * interval * 3),
    ),
    PlanRecurrenceUnit.year => _dayBefore(
      _addMonths(anchor, (index + 1) * interval * 12),
    ),
  };
  return PlanBudgetPeriod(start: start, end: end);
}

/// 规则本身决定的总期数；既没设最多次数也没设结束日时是长期，返回空。
///
/// 期数只看规则（次数上限 / 结束日 / 锚点与周期），不跟随已物化多少期次变；
/// 规则行展示用它，物化后的实例只用于绑定收支等具体操作。
int? planRecurrenceTotalCount(PlanRecurrenceRule rule) {
  final cap = rule.maxOccurrences;
  final endingOn = rule.endingOn == null ? null : planBudgetDay(rule.endingOn!);
  if (cap == null && endingOn == null) return null;
  final anchor = planBudgetDay(rule.anchorDate);
  final limit = cap ?? 1000000;
  var count = 0;
  for (var index = 0; index < limit; index++) {
    final period = _periodAt(anchor, rule.unit, rule.interval, index);
    if (endingOn != null && period.start.isAfter(endingOn)) break;
    count++;
  }
  return count;
}

DateTime _dayBefore(DateTime value) =>
    DateTime(value.year, value.month, value.day - 1);

DateTime _addMonths(DateTime anchor, int months) {
  final total = anchor.month - 1 + months;
  final year = anchor.year + total ~/ 12;
  final month = total % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, anchor.day > lastDay ? lastDay : anchor.day);
}
