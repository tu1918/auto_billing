// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/report.dart';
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
    this.kindLabel,
    this.tag,
  });

  final String title;
  final int amountCents;
  final PlanningCalendarTone tone;
  final DateTime? date;
  final String? kindLabel;
  final String? tag;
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
final class PlanningCalendarCard extends StatefulWidget {
  const PlanningCalendarCard({
    super.key,
    required this.period,
    required this.entries,
    required this.today,
    this.title = '收支日历',
    this.caption,
  });

  final ReportPeriod period;
  final List<PlanningCalendarEntry> entries;
  final DateTime today;
  final String title;
  final String? caption;

  @override
  State<PlanningCalendarCard> createState() => _PlanningCalendarCardState();
}

final class _PlanningCalendarCardState extends State<PlanningCalendarCard> {
  late DateTime _month = DateTime(
    widget.period.start.year,
    widget.period.start.month,
  );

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
      _clampMonth();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final events = [
      for (final entry in widget.entries)
        if (entry.date case final date?)
          if (widget.period.contains(date)) entry,
    ]..sort(_compareEntries);
    final unknown = [
      for (final entry in widget.entries)
        if (entry.date == null) entry,
    ];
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
                      '支出按计划首日、收入按末日进入日历；'
                      '未排期项目放在日期未定。日历只作规划参考，不会改动账户余额。',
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
            _CalendarGrid(
              month: _month,
              period: widget.period,
              entries: events,
              today: widget.today,
            ),
            const SizedBox(height: 14),
            if (events.isEmpty && unknown.isEmpty)
              Text(
                '这个区间暂无计划收支；日历仍然显示。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              for (final (index, entry) in events.indexed) ...[
                if (index > 0) const SizedBox(height: 10),
                _CalendarRow(entry: entry),
              ],
              if (unknown.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  '日期未定 · ${unknown.length} 笔',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                for (final entry in unknown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _CalendarRow(entry: entry),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// 迷你月历：只做日期与流向标记；具体金额在下方列表里。
class _CalendarGrid extends StatelessWidget {
  const _CalendarGrid({
    required this.month,
    required this.period,
    required this.entries,
    required this.today,
  });

  final DateTime month;
  final ReportPeriod period;
  final List<PlanningCalendarEntry> entries;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime(this.today.year, this.today.month, this.today.day);
    final byDay = <int, List<PlanningCalendarEntry>>{};
    for (final entry in entries) {
      final date = entry.date;
      if (date == null) continue;
      if (date.year != month.year || date.month != month.month) continue;
      byDay.putIfAbsent(date.day, () => []).add(entry);
    }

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
      final dayEntries = byDay[day] ?? const [];
      final hasIncome = dayEntries.any(
        (entry) => entry.tone == PlanningCalendarTone.income,
      );
      final hasExpense = dayEntries.any(
        (entry) => entry.tone == PlanningCalendarTone.expense,
      );
      final hasNeutral = dayEntries.any(
        (entry) => entry.tone == PlanningCalendarTone.neutral,
      );
      final isToday =
          date.year == today.year &&
          date.month == today.month &&
          date.day == today.day;
      final markerColors = [
        if (hasIncome) theme.colorScheme.primary,
        if (hasExpense) theme.colorScheme.error,
        if (hasNeutral) theme.colorScheme.onSurfaceVariant,
      ];
      return Expanded(
        child: AspectRatio(
          aspectRatio: 1,
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isToday)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.colorScheme.primary,
                        width: 1.2,
                      ),
                    ),
                    child: const SizedBox.square(dimension: 31),
                  ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$day',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: inRange
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.42,
                              ),
                        fontWeight: isToday ? FontWeight.w700 : null,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 3),
                    SizedBox(
                      width: 26,
                      height: 4,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final (index, color)
                              in markerColors.indexed) ...[
                            if (index > 0) const SizedBox(width: 2),
                            Container(
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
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
          Row(children: [for (final cell in cells.skip(offset).take(7)) cell]),
      ],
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
        SizedBox(
          width: 74,
          child: Text(
            entry.date == null ? '未排期' : _dayLabel(entry.date!),
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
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

String _dayLabel(DateTime date) {
  final now = DateTime.now();
  if (date.year == now.year) return '${date.month}/${date.day}';
  return '${date.year}/${date.month}/${date.day}';
}
