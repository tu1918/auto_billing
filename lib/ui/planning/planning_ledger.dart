import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/derive_party_positions.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/smart_repayment_plan.dart';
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
/// [completed] 与 [unfinished] 只用于已经过去的计划：前者转灰，后者用警告色；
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

final class GoalEntrySource extends PlanningEntrySource {
  const GoalEntrySource(this.summary);

  final PlanSummary summary;
}

final class SmartRepaymentEntrySource extends PlanningEntrySource {
  const SmartRepaymentEntrySource(this.occurrence);

  final SmartRepaymentOccurrence occurrence;
}

/// 往来对象的净头寸色带：债务 / 债权从发生到预计结清的影响区间。
final class PartyDebtEntrySource extends PlanningEntrySource {
  const PartyDebtEntrySource(this.position);

  final PartyPosition position;
}

/// 还没有落到所选区间里的周期计划。规则只是底层时间表，
/// 列表里仍以“计划”的样子展示，点击进入同一条周期编辑页。
final class RecurrenceRuleEntrySource extends PlanningEntrySource {
  const RecurrenceRuleEntrySource(this.rule);

  final PlanRecurrenceRule rule;
}

/// 计划色带的一段：债务 / 债权金额在这段区间内保持不变。
///
/// 金额发生变化的当天会切断成下一段，日历里同色同一行分段展示。
final class PlanningEntrySegment {
  const PlanningEntrySegment({
    required this.start,
    required this.end,
    required this.amountCents,
  });

  /// 首日（含）。
  final DateTime start;

  /// 末日（含）；空表示一直延续到现在（长期负债）。
  final DateTime? end;
  final int amountCents;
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
    this.archived = false,
    this.segments = const [],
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

  /// 已完成并归档：不占统一列表的主区，只在归档入口里出现。
  final bool archived;

  /// 金额分段；空表示整条区间金额不变。债务 / 债权类计划用它在
  /// 金额变化当天切断色带。
  final List<PlanningEntrySegment> segments;

  bool get undated => start == null;

  /// 色带实际要画的分段：没有显式分段时整条区间一段。
  List<PlanningEntrySegment> get bands => segments.isEmpty
      ? [
          if (start != null)
            PlanningEntrySegment(
              start: start!,
              end: end,
              amountCents: amountCents,
            ),
        ]
      : segments;

  /// 覆盖 [day] 的分段金额；没有分段时就是条目金额。
  int? amountOn(DateTime day) {
    if (segments.isEmpty) return amountCents;
    for (final segment in segments) {
      if (day.isBefore(segment.start)) continue;
      if (segment.end != null && day.isAfter(segment.end!)) continue;
      return segment.amountCents;
    }
    return null;
  }
}

/// 日历第一行的每日汇总：当天净收支 × 日预算。
final class PlanningDaySnapshot {
  const PlanningDaySnapshot({
    required this.date,
    required this.netCents,
    required this.incomeCents,
    required this.expenseCents,
    required this.budgetCents,
    required this.forecast,
    required this.hasActivity,
  });

  final DateTime date;
  final int netCents;

  /// 当天收入。过去的日期是已记录流水，未来的日期是计划预计。
  final int incomeCents;

  /// 当天支出，口径与 [incomeCents] 一致。
  final int expenseCents;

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
    required this.actualIncomeCents,
    required this.actualExpenseCents,
  });

  final ReportPeriod period;
  final List<PlanningEntry> entries;

  /// 区间内已记录流水的收入合计（经济口径，不含转移与内部划转）。
  final int actualIncomeCents;

  /// 区间内已记录流水的支出合计，口径与 [actualIncomeCents] 一致。
  final int actualExpenseCents;

  /// 按自然日索引，覆盖整个所选区间。
  final Map<DateTime, PlanningDaySnapshot> days;

  /// entry.id → 稳定颜色种子；全局唯一，灰/黄不在调色板内。
  final Map<String, int> colorSeeds;

  /// 主区条目：未归档的计划。
  List<PlanningEntry> get activeEntries => [
    for (final entry in entries)
      if (!entry.archived) entry,
  ];

  /// 已完成并归档的条目。
  List<PlanningEntry> get archivedEntries => [
    for (final entry in entries)
      if (entry.archived) entry,
  ];

  List<PlanningEntry> get undatedEntries => [
    for (final entry in entries)
      if (entry.undated) entry,
  ];

  /// 有到期日的事：一次性收支、周期期次、往来期次与专项目标。
  ///
  /// 预算不进来。预算是「这段时间要花多少」的一个额度，没有到期日，
  /// 既谈不上完成也谈不上逾期；它超支了是超支，不是逾期。
  List<PlanningEntry> get datedEntries => [
    for (final entry in entries)
      if (entry.source is! BudgetEntrySource) entry,
  ];

  /// 有到期日的事一共有多少条。
  int get planTotalCount => datedEntries.length;

  /// 已经做完的条数：期次已结清、专项目标已结束。
  int get planCompletedCount => datedEntries
      .where((entry) => entry.status == PlanningEntryStatus.completed)
      .length;

  /// 逾期的条数：到期了还没做完。
  int get planOverdueCount => datedEntries
      .where((entry) => entry.status == PlanningEntryStatus.unfinished)
      .length;

  /// 区间里的预算个数（按预算定义算，不按展开的周期条目算）。
  /// 预算只占额度，不参与完成与逾期的计数。
  int get budgetCount => {
    for (final entry in entries)
      if (entry.source case BudgetEntrySource(:final envelope)) envelope.planId,
  }.length;

  /// 某一天落在区间内的计划条目；[end] 为空的长期条目覆盖到最后。
  List<PlanningEntry> entriesOn(DateTime day) => [
    for (final entry in entries)
      if (entry.start != null &&
          !day.isBefore(entry.start!) &&
          (entry.end == null || !day.isAfter(entry.end!)))
        entry,
  ];

  /// 与 [from]–[to] 有交集的计划条目；跨天的计划只出现一次。
  List<PlanningEntry> entriesBetween(DateTime from, DateTime to) => [
    for (final entry in entries)
      if (entry.start != null &&
          (entry.end == null || !entry.end!.isBefore(from)) &&
          !entry.start!.isAfter(to))
        entry,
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
  final borrows = session.view.borrows;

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
            '${envelope.openEnded ? '${_monthDay(start)} 起' : _dateRangeText(start, end)} · '
            '已用 ¥ ${_money(actual)} / ¥ ${_money(limit)}',
        progress: limit <= 0 ? null : (actual / limit).clamp(0.0, 1.0),
        progressLabel: envelope.dailyAvailableCents == null
            ? '已用 ${limit <= 0 ? 0 : (actual * 100 / limit).round()}%'
            : '今日可用 ¥ ${Money(envelope.dailyAvailableCents!)}',
        plainAmount: true,
        archived: status == PlanningEntryStatus.completed,
      ),
    );
  }

  // 2. 一次性收支、周期期次与往来：每一条计划各自成条；时间外规则在
  //    最后统一作为周期计划入口成条，不给用户另开规则列表。
  final occurrenceNodeIds = {
    for (final occurrences in session.planRecurrences.occurrences.values)
      for (final occurrence in occurrences) occurrence.nodeId,
  };
  final dueNodeIds = {
    for (final policy in session.planSemantics.all)
      if (policy.usage == PlanUsage.due) policy.nodeId,
  };
  for (final flow in session.planning.flows) {
    if (!_visibleFlow(flow)) continue;
    // 往来的期次由欠条代表，同一笔债不占两条计划。
    if (flow.spec.kind.isAdvance && _hasBorrow(flow.spec.advanceId, borrows)) {
      continue;
    }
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
    entries.add(
      _entryForFlow(
        flow,
        start,
        end,
        today,
        categoryNames,
        fromRule:
            flow.spec.sourceRuleId != null ||
            occurrenceNodeIds.contains(flow.spec.id),
        isDue: dueNodeIds.contains(flow.spec.id),
      ),
    );
  }

  final txnsById = {for (final txn in session.view.txnsOf()) txn.id: txn};

  // 3. 智能还款计划：由负债账户的真实消费按账期归集。负债从第一笔消费
  // 发生到预计结清（已提前结清的到实际结清日）都在影响收支规划，色带
  // 覆盖整个影响区间；已结清的期次转灰归档，只在日历里保留影响痕迹。
  for (final occurrence in session.smartRepaymentPlans.occurrences) {
    final due = occurrence.dueDate;
    final settled = occurrence.state == SmartRepaymentOccurrenceState.settled;
    final status = settled
        ? PlanningEntryStatus.completed
        : occurrence.state == SmartRepaymentOccurrenceState.overdue
        ? PlanningEntryStatus.unfinished
        : due != null && due.isAfter(today)
        ? PlanningEntryStatus.upcoming
        : PlanningEntryStatus.active;
    final phase = switch (occurrence.state) {
      SmartRepaymentOccurrenceState.accumulating => '累计中',
      SmartRepaymentOccurrenceState.frozen => '已出账',
      SmartRepaymentOccurrenceState.overdue => '已逾期',
      SmartRepaymentOccurrenceState.settled => '已结清',
    };
    final statement = occurrence.statementDate;
    final start = occurrence.impactStart ?? due;
    final end = occurrence.expectedSettleDate;
    // 消费进入、还款冲减都会改变这期的金额：色带在这些天切断。
    final chargeEvents = <PlanningDebtEvent>[
      for (final id in occurrence.chargeTxnIds)
        if (txnsById[id] != null)
          (
            day: dateOnly(txnsById[id]!.occurredAt),
            deltaCents: txnsById[id]!.amountCents,
          ),
      for (final payment in occurrence.payments)
        (day: dateOnly(payment.occurredOn), deltaCents: -payment.amountCents),
    ];
    var segments = start == null
        ? const <PlanningEntrySegment>[]
        : _amountSegments(start: start, end: end, events: chargeEvents);
    if (settled && segments.isNotEmpty && segments.last.end != null) {
      // 结清当天钱才真正离开规划：色带含结清日。
      segments = [
        ...segments.sublist(0, segments.length - 1),
        PlanningEntrySegment(
          start: segments.last.start,
          end: segments.last.end!.add(const Duration(days: 1)),
          amountCents: segments.last.amountCents,
        ),
      ];
    }
    entries.add(
      PlanningEntry(
        id: occurrence.id,
        title: '${occurrence.title}智能还款',
        tag: PlanningEntryTag.due,
        amountCents: settled
            ? occurrence.totalCents
            : occurrence.remainingCents,
        inflow: occurrence.direction == SmartRepaymentDirection.receivable,
        status: status,
        source: SmartRepaymentEntrySource(occurrence),
        start: start,
        end: end ?? start,
        meta: [
          '智能还款',
          if (statement != null) '出账 ${_shortDay(statement)}',
          if (start != null)
            '影响 ${_shortDay(start)}–${end == null ? '现在' : _shortDay(end)}',
          if (due != null && !settled) '${_shortDay(due)} 应还',
          if (settled && occurrence.settledAt != null)
            '${_shortDay(occurrence.settledAt!)} 结清',
          phase,
        ].join(' · '),
        progress: occurrence.totalCents <= 0
            ? null
            : (occurrence.paidCents / occurrence.totalCents).clamp(0.0, 1.0),
        progressLabel: occurrence.paidCents <= 0
            ? null
            : '已还 ¥ ${Money(occurrence.paidCents)} / ¥ ${Money(occurrence.totalCents)}',
        archived: settled,
        segments: segments,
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
    final target = summary.funding?.needCents ?? spec.targetCents ?? 0;
    final inflow =
        spec.targetDirection == PlanTargetDirection.inflow || spec.savingPlan;
    final status = _goalStatus(summary, today);
    final saved = summary.funding?.savedCents ?? 0;
    // 没有目标金额的攒钱计划（随意攒 / 无目标）按已攒显示，不画进度。
    final amount = target > 0 ? target : saved;
    final progress = target <= 0 ? null : (saved / target).clamp(0.0, 1.0);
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
        progressLabel: target <= 0
            ? (saved > 0 ? '已攒 ¥ ${_money(saved)}' : null)
            : '${inflow ? '已攒' : '已留'} ¥ ${_money(saved)} / ¥ ${_money(target)}',
      ),
    );
  }

  // 5. 不在所选区间内的周期计划：不给用户另开一个“生成规则”列表，
  //    只是在同一张周期列表里用“时间外”说明它的下一次期次。
  for (final rule in session.planRecurrences.current.values) {
    if (session.planRecurrences.stoppedOn.containsKey(rule.id)) continue;
    if (rule.defaults.usage != PlanUsage.detail) continue;
    final lastDay = dateOnly(period.end.subtract(const Duration(days: 1)));
    final firstDay = dateOnly(period.start);
    final inside = planRecurrenceSlots(rule, lastDay).any(
      (slot) => _rangesOverlap(
        dateOnly(slot.period.start),
        dateOnly(slot.period.end ?? slot.period.start),
        firstDay,
        lastDay,
      ),
    );
    if (inside) continue;
    final next = nextPlanRecurrenceStart(rule, lastDay);
    if (next == null) continue;
    final inflow = rule.direction == PlanBudgetDirection.inflow;
    entries.add(
      PlanningEntry(
        id: 'rule:${rule.id}',
        title: rule.title,
        tag: PlanningEntryTag.recurring,
        amountCents: rule.amountCents,
        inflow: inflow,
        status: next.isAfter(today)
            ? PlanningEntryStatus.upcoming
            : PlanningEntryStatus.active,
        source: RecurrenceRuleEntrySource(rule),
        start: next,
        end: next,
        meta: '下期 ${_shortDay(next)} · 时间外',
      ),
    );
  }

  // 6. 对外往来（债务 / 债权）：每个对象一条净头寸色带，从第一笔欠条
  //    发生到预计结清；金额变化当天切断。两清的对象转灰留在日历里。
  for (final position in derivePartyPositions(session.view)) {
    final borrows = [
      ...position.receivableBorrows,
      ...position.payableBorrows,
      ...position.settledBorrows,
    ];
    if (borrows.isEmpty) continue;
    final events = <PlanningDebtEvent>[];
    DateTime? start;
    for (final borrow in borrows) {
      final sign = borrow.isPayable ? -1 : 1;
      final born = dateOnly(borrow.borrowedAt);
      if (start == null || born.isBefore(start)) start = born;
      events.add((day: born, deltaCents: sign * borrow.amountCents));
      for (final settlement in borrow.settlements) {
        if (settlement.amountCents <= 0) continue;
        final linked = settlement.txnId == null
            ? null
            : txnsById[settlement.txnId];
        events.add((
          day: dateOnly(linked?.occurredAt ?? settlement.settledAt),
          deltaCents: -sign * settlement.amountCents,
        ));
      }
    }
    if (start == null) continue;
    final settled = position.direction == PartyDirection.settled;
    DateTime? end;
    if (!settled) {
      for (final borrow in [
        ...position.receivableBorrows,
        ...position.payableBorrows,
      ]) {
        final due = borrow.dueAt;
        if (due == null) {
          end = null;
          break;
        }
        final day = dateOnly(due);
        if (end == null || day.isAfter(end)) end = day;
      }
    }
    var segments = _amountSegments(start: start, end: end, events: events);
    if (settled && segments.isNotEmpty && segments.last.end != null) {
      // 结清当天钱才真正离开规划：色带含结清日。
      segments = [
        ...segments.sublist(0, segments.length - 1),
        PlanningEntrySegment(
          start: segments.last.start,
          end: segments.last.end!.add(const Duration(days: 1)),
          amountCents: segments.last.amountCents,
        ),
      ];
    }
    if (segments.isEmpty) continue;
    final bandEnd = settled ? segments.last.end : end;
    entries.add(
      PlanningEntry(
        id: 'party-debt:${position.name}',
        title: position.name,
        tag: PlanningEntryTag.due,
        amountCents: settled
            ? segments.first.amountCents
            : position.netCents.abs(),
        inflow: position.netCents >= 0,
        status: settled
            ? PlanningEntryStatus.completed
            : start.isAfter(today)
            ? PlanningEntryStatus.upcoming
            : PlanningEntryStatus.active,
        source: PartyDebtEntrySource(position),
        start: start,
        end: bandEnd,
        meta: [
          settled ? '无债' : (position.netCents > 0 ? '净待收' : '净待还'),
          '影响 ${_shortDay(start)}–${bandEnd == null ? '现在' : _shortDay(bandEnd)}',
          if (position.receivableCents > 0 && position.payableCents > 0)
            '待收 ¥ ${Money(position.receivableCents)} · '
                '待还 ¥ ${Money(position.payableCents)}',
        ].join(' · '),
        segments: segments,
        archived: settled,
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

  final actual = actualTotals(session: session, period: period);

  return PlanningLedger(
    period: period,
    entries: List.unmodifiable(entries),
    days: Map.unmodifiable(days),
    colorSeeds: Map.unmodifiable(seeds),
    actualIncomeCents: actual.incomeCents,
    actualExpenseCents: actual.expenseCents,
  );
}

String _shortDay(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}.'
    '${value.day.toString().padLeft(2, '0')}';

/// 未结的期次：还没收回、没取消、没结束的还款安排。

bool _hasBorrow(String? advanceId, List<Borrow> borrows) {
  if (advanceId == null || advanceId.isEmpty) return false;
  for (final borrow in borrows) {
    if (borrow.id == advanceId) return true;
  }
  return false;
}

PlanningEntry _entryForFlow(
  FutureFlow flow,
  DateTime? start,
  DateTime? end,
  DateTime today,
  Map<String, String> categoryNames, {
  bool fromRule = false,
  bool isDue = false,
}) {
  final spec = flow.spec;
  final inflow = spec.direction == PlanDirection.inflow;
  final amount = flow.state == FutureFlowState.settled
      ? spec.amount.expectedCents
      : flow.remainingCents;
  final category = spec.categoryId == null
      ? null
      : categoryNames[spec.categoryId];
  final counterparty = spec.counterparty.trim();
  final status = _flowStatus(flow, start, end, today);
  final suffix = [
    if (counterparty.isNotEmpty) counterparty,
    if (category != null) category,
    if (status == PlanningEntryStatus.unfinished) _overdueText(end, today),
  ].join(' · ');
  return PlanningEntry(
    id: 'flow:${spec.id}',
    title: spec.title,
    tag: isDue
        ? PlanningEntryTag.due
        : switch (spec.kind) {
            PlanKind.receivable || PlanKind.payable => PlanningEntryTag.due,
            PlanKind.transfer => PlanningEntryTag.transfer,
            // 周期规则的期次：脱离规则后仍是独立计划，只用标签说明它来自周期。
            PlanKind.income =>
              fromRule ? PlanningEntryTag.recurring : PlanningEntryTag.income,
            PlanKind.expense =>
              fromRule ? PlanningEntryTag.recurring : PlanningEntryTag.budget,
          },
    amountCents: amount,
    inflow: inflow,
    status: status,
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
    archived: status == PlanningEntryStatus.completed,
  );
}

/// 未完成的计划带时间标签：应于是哪天、已经逾期几天。
String _overdueText(DateTime? end, DateTime today) {
  if (end == null) return '没有具体的结清时间';
  final days = today.difference(end).inDays;
  final label =
      '${end.month.toString().padLeft(2, '0')}.${end.day.toString().padLeft(2, '0')}';
  return days > 0 ? '应于 $label · 逾期 $days 天' : '应于 $label';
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
  if (envelope.openEnded) {
    // 长期计划不会因为时间过去而结束。
    return start.isAfter(today)
        ? PlanningEntryStatus.upcoming
        : PlanningEntryStatus.active;
  }
  final end = dateOnly(envelope.periodEnd.subtract(const Duration(days: 1)));
  if (end.isBefore(today)) {
    return envelope.actualCents > envelope.effectiveAllocatedCents
        ? PlanningEntryStatus.unfinished
        : PlanningEntryStatus.completed;
  }
  if (start.isAfter(today)) return PlanningEntryStatus.upcoming;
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

Map<DateTime, PlanningDaySnapshot> _buildDays({
  required LedgerSession session,
  required ReportPeriod period,
  required BudgetView budgetView,
  required DateTime today,
}) {
  final txnsByDay = <DateTime, List<Txn>>{};
  for (final txn in session.view.txnsOf()) {
    final day = dateOnly(txn.occurredAt);
    (txnsByDay[day] ??= []).add(txn);
  }

  final forecastIncome = <DateTime, int>{};
  final forecastExpense = <DateTime, int>{};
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
      forecastIncome[day] = (forecastIncome[day] ?? 0) + flow.remainingCents;
    } else if (flow.spec.kind == PlanKind.expense) {
      forecastExpense[day] = (forecastExpense[day] ?? 0) + flow.remainingCents;
    }
  }

  for (final occurrence in session.smartRepaymentPlans.occurrences) {
    if (occurrence.isSettled) continue;
    final due = occurrence.dueDate;
    if (due == null || due.isBefore(today) || !period.contains(due)) continue;
    scheduled[due] = (scheduled[due] ?? 0) + 1;
  }

  final days = <DateTime, PlanningDaySnapshot>{};
  for (
    var day = dateOnly(period.start);
    day.isBefore(period.end);
    day = DateTime(day.year, day.month, day.day + 1)
  ) {
    final budget = _dailyBudgetFor(budgetView, day);
    if (day.isAfter(today)) {
      final income = forecastIncome[day] ?? 0;
      final expense = forecastExpense[day] ?? 0;
      final has = (scheduled[day] ?? 0) > 0;
      days[day] = PlanningDaySnapshot(
        date: day,
        netCents: income - expense,
        incomeCents: income,
        expenseCents: expense,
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
      incomeCents: income,
      expenseCents: expense,
      budgetCents: budget,
      forecast: false,
      hasActivity: txns.isNotEmpty || isToday,
    );
  }
  return days;
}

/// 区间内已记录流水的收支合计：流水是「已发生」的唯一口径，
/// 不和计划口径混算。
({int incomeCents, int expenseCents}) actualTotals({
  required LedgerSession session,
  required ReportPeriod period,
}) {
  var income = 0;
  var expense = 0;
  for (final txn in session.view.txnsOf()) {
    if (!period.contains(dateOnly(txn.occurredAt))) continue;
    income += txn.countedIncomeCentsUnder(StatsBasis.economic);
    expense += txn.countedExpenseCentsUnder(StatsBasis.economic);
  }
  return (incomeCents: income, expenseCents: expense);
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

/// 债务 / 债权金额的一次变化：正数表示净待收增加，负数表示减少。
typedef PlanningDebtEvent = ({DateTime day, int deltaCents});

/// 把金额变化事件切成色带分段：变化当天切断，金额为零的区间不画。
List<PlanningEntrySegment> _amountSegments({
  required DateTime start,
  required DateTime? end,
  required List<PlanningDebtEvent> events,
}) {
  final byDay = <DateTime, int>{};
  for (final event in events) {
    final day = dateOnly(event.day);
    final clamped = day.isBefore(start) ? start : day;
    byDay[clamped] = (byDay[clamped] ?? 0) + event.deltaCents;
  }
  final days = byDay.keys.toList()..sort();
  final segments = <PlanningEntrySegment>[];
  var running = 0;
  DateTime? segStart;
  for (final day in days) {
    final next = running + byDay[day]!;
    if (running != 0 && segStart != null) {
      segments.add(
        PlanningEntrySegment(
          start: segStart,
          end: day.subtract(const Duration(days: 1)),
          amountCents: running.abs(),
        ),
      );
    }
    running = next;
    segStart = running != 0 ? day : null;
  }
  if (running != 0 && segStart != null) {
    segments.add(
      PlanningEntrySegment(
        start: segStart,
        end: end,
        amountCents: running.abs(),
      ),
    );
  }
  return segments;
}
