import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../theme/brand_colors.dart';

/// 规划页统一列表里的计划标签。
enum PlanningEntryTag {
  due('待收待还'),
  recurring('周期'),
  income('收入计划'),
  budget('支出预算'),
  transfer('资金转移');

  const PlanningEntryTag(this.label);

  final String label;
}

/// 计划在统一列表和收支日历中的状态。
///
/// [completed] 与 [unfinished] 只用于已经过去的计划：前者转灰，后者转黄；
/// 今天及之后的计划使用自己的独立颜色。
enum PlanningEntryStatus {
  completed('已完成'),
  unfinished('未完成'),
  active('进行中'),
  upcoming('待开始');

  const PlanningEntryStatus(this.label);

  final String label;
}

enum PlanningDayStatus { none, under, over }

sealed class PlanningEntrySource {
  const PlanningEntrySource();
}

final class BudgetEntrySource extends PlanningEntrySource {
  const BudgetEntrySource(this.envelope);

  final BudgetEnvelope envelope;
}

final class FlowEntrySource extends PlanningEntrySource {
  const FlowEntrySource(this.flow);

  final FutureFlow flow;
}

final class RecurrenceEntrySource extends PlanningEntrySource {
  const RecurrenceEntrySource(this.rule, this.flows);

  final PlanRecurrenceRule rule;
  final List<FutureFlow> flows;
}

final class GoalEntrySource extends PlanningEntrySource {
  const GoalEntrySource(this.summary);

  final PlanSummary summary;
}

/// 一条统一计划。列表与日历共用同一对象，颜色也由同一条种子分配。
final class PlanningEntry {
  const PlanningEntry({
    required this.id,
    required this.title,
    required this.tag,
    required this.amountCents,
    required this.inflow,
    required this.status,
    required this.source,
    required this.start,
    required this.end,
    required this.meta,
    this.progress,
    this.progressLabel,
    this.plainAmount = false,
  });

  final String id;
  final String title;
  final PlanningEntryTag tag;

  /// 正数金额；方向由 [inflow] 决定。
  final int amountCents;
  final bool inflow;
  final PlanningEntryStatus status;
  final PlanningEntrySource source;

  /// 计划覆盖的首日（含）；空 = 未排期。
  final DateTime? start;

  /// 计划覆盖的末日（含）；空 = 未排期或长期。
  final DateTime? end;
  final String meta;
  final double? progress;
  final String? progressLabel;

  /// 预算额度是上限，不是一笔流出，列表和色带都不加正负号。
  final bool plainAmount;

  bool get undated => start == null;
}

/// 日历第一行的每日汇总：当天净收支 × 日预算。
final class PlanningDaySnapshot {
  const PlanningDaySnapshot({
    required this.date,
    required this.netCents,
    required this.budgetCents,
    required this.forecast,
    required this.hasActivity,
  });

  final DateTime date;
  final int netCents;
  final int? budgetCents;
  final bool forecast;
  final bool hasActivity;

  PlanningDayStatus get status {
    if (!hasActivity || budgetCents == null) return PlanningDayStatus.none;
    if (netCents >= 0) return PlanningDayStatus.under;
    return -netCents > budgetCents!
        ? PlanningDayStatus.over
        : PlanningDayStatus.under;
  }

  int? get overCents {
    final budget = budgetCents;
    if (budget == null || netCents >= 0) return null;
    final spend = -netCents;
    return spend > budget ? spend - budget : null;
  }

  int? get remainingCents {
    final budget = budgetCents;
    if (budget == null || netCents >= 0) return null;
    final spend = -netCents;
    return spend > budget ? null : budget - spend;
  }
}

/// 规划页一次构建出的全部计划、每日汇总与颜色种子。
final class PlanningLedger {
  PlanningLedger({
    required this.period,
    required this.entries,
    required this.days,
    required this.colorSeeds,
  });

  final ReportPeriod period;
  final List<PlanningEntry> entries;

  /// 按自然日索引，覆盖整个所选区间。
  final Map<DateTime, PlanningDaySnapshot> days;

  /// entry.id → 稳定颜色种子；全局唯一，灰/黄不在调色板内。
  final Map<String, int> colorSeeds;

  List<PlanningEntry> get undatedEntries => [
    for (final entry in entries)
      if (entry.undated) entry,
  ];

  int? budgetOn(DateTime day) => days[dateOnly(day)]?.budgetCents;

  PlanningEntry? byId(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}

/// 唯一的规划视图构建入口：预算、一次性收支、周期规则、专项目标全部
/// 投影成同一种 [PlanningEntry]，日期连续的计划只产生一条。
PlanningLedger buildPlanningLedger({
  required LedgerSession session,
  required ReportPeriod period,
}) {
  final today = dateOnly(session.now);
  final budgetView = session.budgetForRange(period.start, period.end);
  final categoryNames = {
    for (final node in session.view.categories.nodes) node.id: node.name,
  };
  final planBudgetTitles = {
    for (final node in session.planBudgetView.nodes) node.id: node.title,
  };
  final entries = <PlanningEntry>[];

  // 1. 支出 / 收入预算：一个预算周期一条连续带。
  for (final envelope in budgetView.envelopes) {
    final start = dateOnly(envelope.periodStart);
    final end = dateOnly(envelope.periodEnd.subtract(const Duration(days: 1)));
    if (!_rangesOverlap(
      start,
      end,
      dateOnly(period.start),
      dateOnly(period.end.subtract(const Duration(days: 1))),
    )) {
      continue;
    }
    final inflow = envelope.direction == PlanDirection.inflow;
    final title =
        planBudgetTitles[envelope.planId] ??
        (envelope.categoryId != null
            ? '${categoryNames[envelope.categoryId] ?? '类目'}预算'
            : '${inflow ? '收入' : '支出'}总预算');
    final status = _budgetStatus(envelope, today);
    final actual = envelope.actualCents;
    final limit = envelope.effectiveAllocatedCents;
    entries.add(
      PlanningEntry(
        id: 'budget:${envelope.planId}:${start.toIso8601String()}',
        title: title,
        tag: inflow ? PlanningEntryTag.income : PlanningEntryTag.budget,
        amountCents: limit,
        inflow: inflow,
        status: status,
        source: BudgetEntrySource(envelope),
        start: start,
        end: end,
        meta:
            '${_dateRangeText(start, end)} · '
            '已用 ¥ ${_money(actual)} / ¥ ${_money(limit)}',
        progress: limit <= 0 ? null : (actual / limit).clamp(0.0, 1.0),
        progressLabel: envelope.dailyAvailableCents == null
            ? '已用 ${limit <= 0 ? 0 : (actual * 100 / limit).round()}%'
            : '今日可用 ¥ ${Money(envelope.dailyAvailableCents!)}',
        plainAmount: true,
      ),
    );
  }

  // 2. 一次性收支与往来；重复期次统一交给下面的规则承载。
  final flowsByRule = <String, List<FutureFlow>>{};
  for (final flow in session.planning.flows) {
    final ruleId = flow.spec.sourceRuleId;
    if (ruleId != null) {
      (flowsByRule[ruleId] ??= []).add(flow);
      continue;
    }
    if (!_visibleFlow(flow)) continue;
    final start = _flowStart(flow);
    final end = _flowEnd(flow);
    if (start != null &&
        !_rangesOverlap(
          start,
          end ?? start,
          dateOnly(period.start),
          dateOnly(period.end.subtract(const Duration(days: 1))),
        ) &&
        flow.state != FutureFlowState.overdue) {
      continue;
    }
    entries.add(_entryForFlow(flow, start, end, today, categoryNames));
  }

  // 3. 周期规则：一条规则只出现一次，不再把每个期次拆成多条计划。
  for (final rule in session.planRecurrences.current.values) {
    final flows = flowsByRule[rule.id] ?? const <FutureFlow>[];
    final slots = planRecurrenceSlots(
      rule,
      period.end.subtract(const Duration(days: 1)),
    ).where((slot) => slot.period.end.isAfter(period.start)).toList();
    final stoppedOn = session.planRecurrences.stoppedOn[rule.id];
    final endedOn = stoppedOn ?? rule.endingOn;
    if (endedOn != null && dateOnly(endedOn).isBefore(dateOnly(period.start))) {
      continue;
    }
    final inRange = slots
        .where((slot) => !slot.period.start.isAfter(period.end))
        .toList();
    if (inRange.isEmpty && stoppedOn == null) continue;
    final start = inRange.isEmpty ? null : dateOnly(inRange.first.period.start);
    final end = inRange.isEmpty ? null : dateOnly(inRange.last.period.end);
    final status = _ruleStatus(rule, flows, today, stoppedOn);
    final next = _nextRuleDate(rule, today);
    entries.add(
      PlanningEntry(
        id: 'rule:${rule.id}',
        title: rule.title,
        tag: PlanningEntryTag.recurring,
        amountCents: rule.amountCents,
        inflow: rule.direction == PlanBudgetDirection.inflow,
        status: status,
        source: RecurrenceEntrySource(rule, flows),
        start: start,
        end: end,
        meta:
            '${_recurrenceLabel(rule)}'
            '${next == null ? '' : ' · 下次 ${_monthDay(next)}'}',
      ),
    );
  }

  // 4. 专项目标：按目标方向落进收入计划 / 支出预算标签。
  for (final item in session.unifiedPlans) {
    if (item is! SpecialPlanItem) continue;
    final summary = item.summary;
    if (summary.hidden) continue;
    final spec = summary.plan.spec;
    var start = summary.effectiveStartAt ?? spec.startAt;
    var end = summary.effectiveEndAt ?? spec.endAt;
    if (end != null && dateOnly(end).isBefore(dateOnly(period.start))) {
      continue;
    }
    // 长期目标没有起点时，从当前区间的第一日画起；不能因为缺开始日
    // 就被踢到「未排期」，否则它不会出现在收支日历里。
    start ??= today.isAfter(period.start) ? today : period.start;
    end ??= period.end.subtract(const Duration(days: 1));
    final amount = summary.funding?.needCents ?? spec.targetCents ?? 0;
    final inflow = spec.targetDirection == PlanTargetDirection.inflow;
    final status = _goalStatus(summary, today);
    final saved = summary.funding?.savedCents ?? 0;
    final progress = amount <= 0 ? null : (saved / amount).clamp(0.0, 1.0);
    entries.add(
      PlanningEntry(
        id: 'goal:${summary.plan.id}',
        title: spec.title,
        tag: inflow ? PlanningEntryTag.income : PlanningEntryTag.budget,
        amountCents: amount,
        inflow: inflow,
        status: status,
        source: GoalEntrySource(summary),
        start: dateOnly(start),
        end: dateOnly(end),
        meta:
            '${_dateRangeText(dateOnly(start), dateOnly(end))}'
            ' · ${_phaseLabel(summary.phase)}',
        progress: progress,
        progressLabel: amount <= 0
            ? null
            : '${inflow ? '已攒' : '已留'} ¥ ${_money(saved)} / ¥ ${_money(amount)}',
      ),
    );
  }

  entries.sort(_compareEntries);

  final seeds = _assignColorSeeds(entries);
  final days = _buildDays(
    session: session,
    period: period,
    budgetView: budgetView,
    today: today,
  );

  return PlanningLedger(
    period: period,
    entries: List.unmodifiable(entries),
    days: Map.unmodifiable(days),
    colorSeeds: Map.unmodifiable(seeds),
  );
}

PlanningEntry _entryForFlow(
  FutureFlow flow,
  DateTime? start,
  DateTime? end,
  DateTime today,
  Map<String, String> categoryNames,
) {
  final spec = flow.spec;
  final inflow = spec.direction == PlanDirection.inflow;
  final amount = flow.state == FutureFlowState.settled
      ? spec.amount.expectedCents
      : flow.remainingCents;
  final category = spec.categoryId == null
      ? null
      : categoryNames[spec.categoryId];
  final counterparty = spec.counterparty.trim();
  final suffix = [
    if (counterparty.isNotEmpty) counterparty,
    if (category != null) category,
  ].join(' · ');
  return PlanningEntry(
    id: 'flow:${spec.id}',
    title: spec.title,
    tag: switch (spec.kind) {
      PlanKind.receivable || PlanKind.payable => PlanningEntryTag.due,
      PlanKind.income => PlanningEntryTag.income,
      PlanKind.expense => PlanningEntryTag.budget,
      PlanKind.transfer => PlanningEntryTag.transfer,
    },
    amountCents: amount,
    inflow: inflow,
    status: _flowStatus(flow, start, end, today),
    source: FlowEntrySource(flow),
    start: start,
    end: end,
    meta:
        '${_dateRangeText(start, end)}'
        '${suffix.isEmpty ? '' : ' · $suffix'}',
    progress: spec.amount.expectedCents <= 0
        ? null
        : (flow.settledCents / spec.amount.expectedCents).clamp(0.0, 1.0),
    progressLabel: flow.settledCents <= 0
        ? null
        : '已结 ¥ ${_money(flow.settledCents)} / ¥ ${_money(spec.amount.expectedCents)}',
  );
}

PlanningEntryStatus _flowStatus(
  FutureFlow flow,
  DateTime? start,
  DateTime? end,
  DateTime today,
) {
  if (flow.state == FutureFlowState.settled) {
    return PlanningEntryStatus.completed;
  }
  if (flow.state == FutureFlowState.overdue ||
      (end != null && end.isBefore(today))) {
    return PlanningEntryStatus.unfinished;
  }
  if (start != null && start.isAfter(today)) {
    return PlanningEntryStatus.upcoming;
  }
  return PlanningEntryStatus.active;
}

PlanningEntryStatus _budgetStatus(BudgetEnvelope envelope, DateTime today) {
  final start = dateOnly(envelope.periodStart);
  final end = dateOnly(envelope.periodEnd.subtract(const Duration(days: 1)));
  if (end.isBefore(today)) {
    return envelope.actualCents > envelope.effectiveAllocatedCents
        ? PlanningEntryStatus.unfinished
        : PlanningEntryStatus.completed;
  }
  if (start.isAfter(today)) return PlanningEntryStatus.upcoming;
  return PlanningEntryStatus.active;
}

PlanningEntryStatus _ruleStatus(
  PlanRecurrenceRule rule,
  List<FutureFlow> flows,
  DateTime today,
  DateTime? stoppedOn,
) {
  if (flows.any((flow) => flow.state == FutureFlowState.overdue)) {
    return PlanningEntryStatus.unfinished;
  }
  final ended = stoppedOn ?? rule.endingOn;
  if (ended != null && dateOnly(ended).isBefore(today)) {
    return PlanningEntryStatus.completed;
  }
  final anchor = dateOnly(rule.anchorDate);
  if (anchor.isAfter(today) && stoppedOn == null) {
    return PlanningEntryStatus.upcoming;
  }
  return PlanningEntryStatus.active;
}

PlanningEntryStatus _goalStatus(PlanSummary summary, DateTime today) {
  if (summary.plan.closed) return PlanningEntryStatus.completed;
  if (summary.phase == PlanPhase.expired) return PlanningEntryStatus.unfinished;
  if (summary.phase == PlanPhase.upcoming) return PlanningEntryStatus.upcoming;
  return PlanningEntryStatus.active;
}

DateTime? _flowStart(FutureFlow flow) {
  final spec = flow.spec;
  final window = spec.expectedWindow;
  if (window != null) return dateOnly(window.from);
  final at = spec.expectedAt;
  return at == null ? null : dateOnly(at);
}

DateTime? _flowEnd(FutureFlow flow) {
  final spec = flow.spec;
  final window = spec.expectedWindow;
  if (window != null) {
    return dateOnly(window.to.subtract(const Duration(days: 1)));
  }
  final at = spec.expectedAt;
  return at == null ? null : dateOnly(at);
}

bool _visibleFlow(FutureFlow flow) {
  return switch (flow.state) {
    FutureFlowState.planned ||
    FutureFlowState.due ||
    FutureFlowState.overdue ||
    FutureFlowState.partiallySettled ||
    FutureFlowState.settled => true,
    FutureFlowState.skipped ||
    FutureFlowState.cancelled ||
    FutureFlowState.superseded => false,
  };
}

DateTime? _nextRuleDate(PlanRecurrenceRule rule, DateTime today) {
  for (final slot in planRecurrenceSlots(
    rule,
    DateTime(today.year + 3, today.month, today.day),
  )) {
    if (!slot.period.start.isBefore(today)) return slot.period.start;
  }
  return null;
}

Map<DateTime, PlanningDaySnapshot> _buildDays({
  required LedgerSession session,
  required ReportPeriod period,
  required BudgetView budgetView,
  required DateTime today,
}) {
  final txnsByDay = <DateTime, List<Txn>>{};
  for (final txn in session.view.txns) {
    final day = dateOnly(txn.occurredAt);
    (txnsByDay[day] ??= []).add(txn);
  }

  final forecastNet = <DateTime, int>{};
  final scheduled = <DateTime, int>{};
  for (final flow in session.planning.flows) {
    if (!_visibleFlow(flow)) continue;
    if (flow.state == FutureFlowState.settled) continue;
    final day = flow.spec.direction == PlanDirection.inflow
        ? _flowEnd(flow)
        : _flowStart(flow);
    if (day == null) continue;
    if (day.isBefore(today) || !period.contains(day)) continue;
    scheduled[day] = (scheduled[day] ?? 0) + 1;
    if (flow.spec.kind == PlanKind.income) {
      forecastNet[day] = (forecastNet[day] ?? 0) + flow.remainingCents;
    } else if (flow.spec.kind == PlanKind.expense) {
      forecastNet[day] = (forecastNet[day] ?? 0) - flow.remainingCents;
    }
  }

  final days = <DateTime, PlanningDaySnapshot>{};
  for (
    var day = dateOnly(period.start);
    day.isBefore(period.end);
    day = DateTime(day.year, day.month, day.day + 1)
  ) {
    final budget = _dailyBudgetFor(budgetView, day);
    if (day.isAfter(today)) {
      final net = forecastNet[day] ?? 0;
      final has = (scheduled[day] ?? 0) > 0;
      days[day] = PlanningDaySnapshot(
        date: day,
        netCents: net,
        budgetCents: budget,
        forecast: true,
        hasActivity: has,
      );
      continue;
    }
    final txns = txnsByDay[day] ?? const <Txn>[];
    var income = 0;
    var expense = 0;
    for (final txn in txns) {
      income += txn.countedIncomeCentsUnder(StatsBasis.economic);
      expense += txn.countedExpenseCentsUnder(StatsBasis.economic);
    }
    final isToday = day == today;
    days[day] = PlanningDaySnapshot(
      date: day,
      netCents: income - expense,
      budgetCents: budget,
      forecast: false,
      hasActivity: txns.isNotEmpty || isToday,
    );
  }
  return days;
}

int? _dailyBudgetFor(BudgetView view, DateTime day) {
  var total = 0;
  var found = false;
  for (final envelope in view.envelopes) {
    if (envelope.direction != PlanDirection.outflow) continue;
    if (envelope.scope != BudgetScope.total) continue;
    if (day.isBefore(dateOnly(envelope.periodStart)) ||
        !day.isBefore(dateOnly(envelope.periodEnd))) {
      continue;
    }
    found = true;
    final totalDays = envelope.periodDaysTotal;
    final daily = envelope.hasPace
        ? envelope.dailyPaceCents!
        : (envelope.spendableCents / totalDays).floor();
    total += daily;
  }
  return found ? total : null;
}

Map<String, int> _assignColorSeeds(List<PlanningEntry> entries) {
  final sorted = [...entries]..sort((a, b) => a.id.compareTo(b.id));
  final used = <int>{};
  final seeds = <String, int>{};
  for (final entry in sorted) {
    var seed = _stableHash(entry.id) % PlanningPalette._base.length;
    while (!used.add(seed)) {
      seed++;
    }
    seeds[entry.id] = seed;
  }
  return seeds;
}

int _stableHash(String value) {
  var hash = 0x811c9dc5;
  for (final unit in value.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

int _compareEntries(PlanningEntry a, PlanningEntry b) {
  final rank = {
    PlanningEntryStatus.unfinished: 0,
    PlanningEntryStatus.active: 1,
    PlanningEntryStatus.upcoming: 2,
    PlanningEntryStatus.completed: 3,
  };
  final byStatus = rank[a.status]!.compareTo(rank[b.status]!);
  if (byStatus != 0) return byStatus;
  final aStart = a.start;
  final bStart = b.start;
  if (aStart == null && bStart == null) return a.title.compareTo(b.title);
  if (aStart == null) return 1;
  if (bStart == null) return -1;
  final byDate = aStart.compareTo(bStart);
  return byDate != 0 ? byDate : a.title.compareTo(b.title);
}

bool _rangesOverlap(
  DateTime aStart,
  DateTime aEnd,
  DateTime bStart,
  DateTime bEnd,
) => !aEnd.isBefore(bStart) && !aStart.isAfter(bEnd);

DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String _dateRangeText(DateTime? start, DateTime? end) {
  if (start == null && end == null) return '未排期';
  if (start == null) return '至 ${_monthDay(end!)}';
  if (end == null || start == end) return _monthDay(start);
  return '${_monthDay(start)}–${_monthDay(end)}';
}

String _monthDay(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';

String planningMoney(int cents) => _money(cents);

String _money(int cents) {
  final sign = cents < 0 ? '-' : '';
  final magnitude = cents.abs();
  final yuan = magnitude ~/ 100;
  final fraction = magnitude % 100;
  final body = fraction == 0
      ? _group(yuan)
      : '${_group(yuan)}.${fraction.toString().padLeft(2, '0')}';
  return '$sign$body';
}

String _group(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return buffer.toString();
}

String _recurrenceLabel(PlanRecurrenceRule rule) {
  final unit = switch (rule.unit) {
    PlanRecurrenceUnit.day => '日',
    PlanRecurrenceUnit.week => '周',
    PlanRecurrenceUnit.month => '月',
    PlanRecurrenceUnit.quarter => '季',
    PlanRecurrenceUnit.year => '年',
  };
  return rule.interval == 1 ? '每$unit' : '每 ${rule.interval} $unit';
}

String _phaseLabel(PlanPhase phase) => switch (phase) {
  PlanPhase.upcoming => '即将开始',
  PlanPhase.active => '进行中',
  PlanPhase.expired => '已过期',
  PlanPhase.closed => '已结束',
  PlanPhase.paused => '已暂停',
};

/// 计划独立色。灰色与黄色只表示状态，不进入调色板。
abstract final class PlanningPalette {
  static List<int> get _base => PlanningColors.palette;

  static Color colorFor(int seed, Brightness brightness) {
    if (seed < _base.length) {
      final color = Color(_base[seed]);
      if (brightness == Brightness.light) return color;
      return HSLColor.fromColor(color)
          .withLightness(
            (HSLColor.fromColor(color).lightness + 0.12).clamp(0.0, 1.0),
          )
          .toColor();
    }
    final n = seed - _base.length;
    var hue = (210 + n * 137.508) % 360.0;
    if (hue >= 38 && hue <= 78) hue = (hue + 48) % 360;
    final saturation = 0.58 + (n % 3) * 0.05;
    final lightness =
        (brightness == Brightness.light ? 0.45 : 0.58) + (n % 4) * 0.035;
    return HSLColor.fromAHSL(
      1,
      hue,
      saturation,
      lightness.clamp(0.0, 1.0),
    ).toColor();
  }
}
