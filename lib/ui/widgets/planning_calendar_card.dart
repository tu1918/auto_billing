// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/funding_allocation.dart';
import '../../domain/model/cash_timeline.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/report.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_glass_card.dart';
import 'ledger_help_tip.dart';

enum PlanningCalendarTone { income, expense, neutral }

/// 日历里的一笔参考收支。计划编辑页可以把尚未保存的草稿项一起传入。
final class PlanningCalendarEntry {
  const PlanningCalendarEntry({
    required this.title,
    required this.amountCents,
    required this.tone,
    this.date,
    this.endDate,
    this.kindLabel,
    this.tag,
  });

  final String title;
  final int amountCents;
  final PlanningCalendarTone tone;
  final DateTime? date;

  /// 影响持续到该日之前；空表示只在 [date] 当天发生。
  final DateTime? endDate;
  final String? kindLabel;
  final String? tag;
}

/// 统一列出需求及其明确资金安排。预算安排和资金预留会覆盖整个有效区间，
/// 条件收入不会被画成已经到账。
List<PlanningCalendarEntry> planningCalendarEntriesForSession({
  required LedgerSession session,
  required Iterable<FutureFlow> flows,
}) {
  final entries = planningCalendarEntriesFromFlows(flows);
  String demandTitle(String id) =>
      session.planView.summaryById(id)?.plan.spec.title ?? '专项目标';
  for (final state in session.fundingAllocationStates) {
    final allocation = state.allocation;
    final rawEnd =
        state.revokedFrom != null &&
            state.revokedFrom!.isBefore(allocation.endsOn)
        ? state.revokedFrom!
        : allocation.endsOn;
    final title = demandTitle(allocation.demandId);
    switch (allocation.source) {
      case SpendingAllowanceSource():
        if (!rawEnd.isAfter(allocation.startsOn)) continue;
        entries.add(
          PlanningCalendarEntry(
            title: '为「$title」安排预算',
            amountCents: allocation.amountCents,
            tone: PlanningCalendarTone.neutral,
            date: allocation.startsOn,
            endDate: rawEnd,
            kindLabel: '预算安排',
            tag: '只减少消费额度',
          ),
        );
      case FreeFundsSource():
        if (!rawEnd.isAfter(allocation.startsOn)) continue;
        entries.add(
          PlanningCalendarEntry(
            title: '为「$title」预留资金',
            amountCents: allocation.amountCents,
            tone: PlanningCalendarTone.neutral,
            date: allocation.startsOn,
            endDate: rawEnd,
            kindLabel: '资金预留',
            tag: '占用可支配资金',
          ),
        );
      case ExpectedIncomeSource(:final occurrenceDate):
        entries.add(
          PlanningCalendarEntry(
            title: '用预期收入安排「$title」',
            amountCents: allocation.amountCents,
            tone: PlanningCalendarTone.neutral,
            date: occurrenceDate,
            kindLabel: '收入安排',
            tag: '到账前为条件项',
          ),
        );
    }
  }
  entries.sort(_compareEntries);
  return entries;
}

/// 把未来收支转成日历条目。调用方仍可自行追加未保存的计划草稿。
List<PlanningCalendarEntry> planningCalendarEntriesFromFlows(
  Iterable<FutureFlow> flows,
) {
  final entries = <PlanningCalendarEntry>[];
  for (final flow in flows) {
    if (!_open(flow.state)) continue;
    final spec = flow.spec;
    final remaining = flow.remainingCents;
    if (remaining <= 0) continue;
    final first = spec.expectedAt ?? spec.expectedWindow?.from;
    final last =
        spec.expectedWindow?.to.subtract(const Duration(days: 1)) ??
        spec.expectedAt;
    final neutral = spec.kind == PlanKind.transfer || spec.kind.isAdvance;
    final income = spec.direction == PlanDirection.inflow;
    entries.add(
      PlanningCalendarEntry(
        title: spec.title,
        amountCents: remaining,
        date: first == null || last == null ? null : (income ? last : first),
        tone: neutral
            ? PlanningCalendarTone.neutral
            : income
            ? PlanningCalendarTone.income
            : PlanningCalendarTone.expense,
        kindLabel: switch (spec.kind) {
          PlanKind.transfer => '转移',
          PlanKind.receivable || PlanKind.payable => '归还',
          _ => income ? '收入' : '支出',
        },
        tag: switch (flow.state) {
          FutureFlowState.overdue => '待确认',
          FutureFlowState.partiallySettled => '部分结清',
          _ => spec.commitment == CommitmentKind.committed ? '已承诺' : '预计',
        },
      ),
    );
  }
  entries.sort(_compareEntries);
  return entries;
}

int _compareEntries(PlanningCalendarEntry a, PlanningCalendarEntry b) {
  final aDate = a.date;
  final bDate = b.date;
  if (aDate == null && bDate == null) return 0;
  if (aDate == null) return 1;
  if (bDate == null) return -1;
  return aDate.compareTo(bDate);
}

/// 规划与计划编辑页共用的区间日历。
/// 月历格子里内嵌当天计划标记；点击日期弹出当天明细。
final class PlanningCalendarCard extends StatefulWidget {
  const PlanningCalendarCard({
    super.key,
    required this.period,
    required this.entries,
    required this.today,
    this.title = '收支日历',
    this.caption,
    this.timeline,
  });

  final ReportPeriod period;
  final List<PlanningCalendarEntry> entries;
  final DateTime today;
  final String title;
  final String? caption;
  final FinancialTimeline? timeline;

  @override
  State<PlanningCalendarCard> createState() => _PlanningCalendarCardState();
}

final class _PlanningCalendarCardState extends State<PlanningCalendarCard> {
  late DateTime _month = DateTime(
    widget.period.start.year,
    widget.period.start.month,
  );

  /// 当前选中查看详情的日（1-based）；null = 没有选中。
  int? _selectedDay;

  DateTime get _lastMonth => DateTime(
    widget.period.end.subtract(const Duration(days: 1)).year,
    widget.period.end.subtract(const Duration(days: 1)).month,
  );

  @override
  void didUpdateWidget(covariant PlanningCalendarCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newStart = DateTime(
      widget.period.start.year,
      widget.period.start.month,
    );
    if (newStart !=
        DateTime(oldWidget.period.start.year, oldWidget.period.start.month)) {
      _month = newStart;
      _selectedDay = null;
    }
    _clampMonth();
  }

  void _clampMonth() {
    final first = DateTime(widget.period.start.year, widget.period.start.month);
    final last = _lastMonth;
    if (_month.isBefore(first)) _month = first;
    if (_month.isAfter(last)) _month = last;
  }

  void _shiftMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _selectedDay = null;
      _clampMonth();
    });
  }

  /// 当月有排期的条目，按日分组。
  Map<int, List<PlanningCalendarEntry>> get _byDay {
    final byDay = <int, List<PlanningCalendarEntry>>{};
    for (final entry in widget.entries) {
      final date = entry.date;
      if (date == null) continue;
      final end =
          entry.endDate ?? DateTime(date.year, date.month, date.day + 1);
      var day = date;
      while (day.isBefore(end)) {
        if (day.year == _month.year &&
            day.month == _month.month &&
            widget.period.contains(day)) {
          (byDay[day.day] ??= []).add(entry);
        }
        day = DateTime(day.year, day.month, day.day + 1);
      }
    }
    for (final list in byDay.values) {
      list.sort(_compareEntries);
    }
    return byDay;
  }

  List<PlanningCalendarEntry> get _unscheduled => [
    for (final entry in widget.entries)
      if (entry.date == null) entry,
  ];

  void _openDay(int day) {
    setState(() => _selectedDay = day);
    final date = DateTime(_month.year, _month.month, day);
    final entries = _byDay[day] ?? const <PlanningCalendarEntry>[];
    showLedgerModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DayDetailSheet(date: date, entries: entries),
    ).whenComplete(() {
      if (mounted) setState(() => _selectedDay = null);
    });
  }

  void _openUnscheduled() {
    final entries = _unscheduled;
    if (entries.isEmpty) return;
    showLedgerModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DayDetailSheet(title: '日期未定', entries: entries),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byDay = _byDay;
    final unknown = _unscheduled;
    final firstMonth = DateTime(
      widget.period.start.year,
      widget.period.start.month,
    );
    return LedgerGlassCard(
      key: const ValueKey('planning-calendar-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.title, style: theme.textTheme.titleMedium),
                ),
                const LedgerHelpTip(
                  message:
                      '点击日期查看当天计划明细；'
                      '日历只作规划参考，不会改动账户余额。',
                ),
              ],
            ),
            if (widget.caption case final caption?) ...[
              const SizedBox(height: 3),
              Text(
                caption,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (widget.timeline case final timeline?) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    timeline.points.first.freeFundsCents == null
                        ? '当前可用资金未知'
                        : '当前可用 ¥ ${Money(timeline.points.first.freeFundsCents!)}',
                    style: theme.textTheme.labelMedium,
                  ),
                  if (timeline.lowestProjectedCents case final lowest?)
                    Text(
                      '预测最低 ¥ ${Money(lowest)}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: lowest < 0 ? theme.colorScheme.error : null,
                      ),
                    ),
                  if (timeline.conditionalIncomeCents > 0)
                    Text(
                      '待收另列 ¥ ${Money(timeline.conditionalIncomeCents)}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                IconButton(
                  key: const ValueKey('planning-calendar-prev'),
                  tooltip: '上一月',
                  onPressed: _month.isAfter(firstMonth)
                      ? () => _shiftMonth(-1)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Text(
                    '${_month.year} 年 ${_month.month} 月',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('planning-calendar-next'),
                  tooltip: '下一月',
                  onPressed: _month.isBefore(_lastMonth)
                      ? () => _shiftMonth(1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _MonthGrid(
              month: _month,
              period: widget.period,
              byDay: byDay,
              today: widget.today,
              selectedDay: _selectedDay,
              onDayTap: _openDay,
            ),
            if (unknown.isNotEmpty) ...[
              const SizedBox(height: 10),
              _UnscheduledRow(count: unknown.length, onTap: _openUnscheduled),
            ],
            if (byDay.isEmpty && unknown.isEmpty) ...[
              const SizedBox(height: 10),
              Text(
                '这个区间暂无计划收支。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 月历格子：数字 + 当天计划的内联标记；最多两条，超出折成 +N。
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.period,
    required this.byDay,
    required this.today,
    required this.selectedDay,
    required this.onDayTap,
  });

  final DateTime month;
  final ReportPeriod period;
  final Map<int, List<PlanningCalendarEntry>> byDay;
  final DateTime today;
  final int? selectedDay;
  final void Function(int day) onDayTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime(this.today.year, this.today.month, this.today.day);

    Widget weekday(String label) => Expanded(
      child: Center(
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );

    Widget dayCell(int day) {
      final date = DateTime(month.year, month.month, day);
      final inRange = period.contains(date);
      final entries = byDay[day] ?? const <PlanningCalendarEntry>[];
      final isSelected = selectedDay == day;
      final isToday =
          date.year == today.year &&
          date.month == today.month &&
          date.day == today.day;
      return Expanded(
        child: _DayCell(
          date: date,
          entries: entries,
          inRange: inRange,
          isToday: isToday,
          isSelected: isSelected,
          onTap: inRange ? () => onDayTap(day) : null,
        ),
      );
    }

    final leadingDays = DateTime(month.year, month.month).weekday - 1;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cells = [
      for (var index = 0; index < leadingDays; index++)
        const Expanded(child: SizedBox.shrink()),
      for (var day = 1; day <= daysInMonth; day++) dayCell(day),
    ];
    while (cells.length % 7 != 0) {
      cells.add(const Expanded(child: SizedBox.shrink()));
    }

    return Column(
      children: [
        Row(
          children: [
            for (final label in ['一', '二', '三', '四', '五', '六', '日'])
              weekday(label),
          ],
        ),
        const SizedBox(height: 4),
        for (var offset = 0; offset < cells.length; offset += 7)
          IntrinsicHeight(
            child: Row(
              children: [for (final cell in cells.skip(offset).take(7)) cell],
            ),
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.entries,
    required this.inRange,
    required this.isToday,
    required this.isSelected,
    this.onTap,
  });

  final DateTime date;
  final List<PlanningCalendarEntry> entries;
  final bool inRange;
  final bool isToday;
  final bool isSelected;
  final VoidCallback? onTap;

  static const _maxPills = 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overflow = entries.length - _maxPills;
    final shown = entries.take(_maxPills);
    final numberStyle = theme.textTheme.labelMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget number;
    if (isToday) {
      number = Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: theme.colorScheme.primary,
        ),
        child: Text(
          '${date.day}',
          style: numberStyle?.copyWith(
            color: theme.colorScheme.onPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    } else {
      number = SizedBox(
        height: 24,
        child: Center(child: Text('${date.day}', style: numberStyle)),
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: context.ledgerShapes.circular(8),
      child: Opacity(
        opacity: inRange ? 1 : 0.35,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          clipBehavior: Clip.hardEdge,
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: context.ledgerShapes.circular(8),
            color: isSelected
                ? theme.colorScheme.primary.withValues(alpha: 0.10)
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              number,
              const SizedBox(height: 2),
              for (final entry in shown)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: _PlanPill(entry: entry),
                ),
              if (overflow > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '+$overflow',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 日历格子里的内联计划标记：彩色小圆点 + 计划标题。
class _PlanPill extends StatelessWidget {
  const _PlanPill({required this.entry});

  final PlanningCalendarEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (entry.tone) {
      PlanningCalendarTone.income => theme.colorScheme.primary,
      PlanningCalendarTone.expense => theme.colorScheme.error,
      PlanningCalendarTone.neutral => theme.colorScheme.onSurfaceVariant,
    };
    return Container(
      height: 15,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        borderRadius: context.ledgerShapes.circular(4),
        color: color.withValues(alpha: 0.12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: context.ledgerType(9),
                height: 1,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「日期未定」行：点击弹出未排期条目明细。
class _UnscheduledRow extends StatelessWidget {
  const _UnscheduledRow({required this.count, this.onTap});

  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: context.ledgerShapes.circular(8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: context.ledgerShapes.circular(8),
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
        ),
        child: Row(
          children: [
            Icon(
              Icons.event_busy_rounded,
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              '日期未定 · $count 笔',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 点击日期或「日期未定」后弹出的当天计划明细。
class _DayDetailSheet extends StatelessWidget {
  const _DayDetailSheet({required this.entries, this.date, this.title});

  final List<PlanningCalendarEntry> entries;
  final DateTime? date;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekdayLabel = date == null
        ? ''
        : ' · ${['周一', '周二', '周三', '周四', '周五', '周六', '周日'][date!.weekday - 1]}';
    final heading = title ?? '${date!.month} 月 ${date!.day} 日$weekdayLabel';
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.65,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(heading, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                '${entries.length} 笔计划',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      '当天没有计划收支。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                for (final (index, entry) in entries.indexed) ...[
                  if (index > 0) const SizedBox(height: 10),
                  _CalendarRow(entry: entry),
                ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CalendarRow extends StatelessWidget {
  const _CalendarRow({required this.entry});

  final PlanningCalendarEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (entry.tone) {
      PlanningCalendarTone.income => theme.colorScheme.primary,
      PlanningCalendarTone.expense => theme.colorScheme.error,
      PlanningCalendarTone.neutral => theme.colorScheme.onSurfaceVariant,
    };
    final sign = switch (entry.tone) {
      PlanningCalendarTone.income => '+',
      PlanningCalendarTone.expense => '-',
      PlanningCalendarTone.neutral => '',
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 4,
          height: 36,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            borderRadius: context.ledgerShapes.circular(2),
            color: color,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              if (entry.kindLabel != null || entry.tag != null) ...[
                const SizedBox(height: 2),
                Text(
                  [entry.kindLabel, entry.tag]
                      .whereType<String>()
                      .where((value) => value.isNotEmpty)
                      .join(' · '),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${sign.isEmpty ? '' : '$sign '}¥ ${Money(entry.amountCents)}',
          style: theme.textTheme.labelLarge?.copyWith(
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

const _calendarOpenStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

bool _open(FutureFlowState state) => _calendarOpenStates.contains(state);
