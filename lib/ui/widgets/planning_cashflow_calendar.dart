// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../planning/planning_ledger.dart';
import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_glass_card.dart';

/// 收支日历：日期是列，第一行是当天净收支 × 日预算，下面每个计划一条
/// 连续色带。同一个计划跨多少天都只画一条，色带起点用计划自己的颜色。
final class PlanningCashflowCalendar extends StatefulWidget {
  const PlanningCashflowCalendar({
    super.key,
    required this.ledger,
    required this.month,
    required this.today,
    required this.onEntryTap,
    this.onMonthChanged,
    this.showContainer = false,
  });

  final PlanningLedger ledger;

  /// 当前展示的月份；由页面持有，箭头切换后重建整页的区间与列表。
  final DateTime month;
  final DateTime today;
  final ValueChanged<PlanningEntry> onEntryTap;
  final ValueChanged<DateTime>? onMonthChanged;
  final bool showContainer;

  @override
  State<PlanningCashflowCalendar> createState() =>
      _PlanningCashflowCalendarState();
}

class _PlanningCashflowCalendarState extends State<PlanningCashflowCalendar> {
  static const double _dayWidth = 64;
  static const double _laneHeight = 30;

  final ScrollController _scroll = ScrollController();
  late DateTime _month;

  DateTime get _periodFirstMonth => DateTime(
    widget.ledger.period.start.year,
    widget.ledger.period.start.month,
  );

  DateTime get _periodLastMonth {
    final last = widget.ledger.period.end.subtract(const Duration(days: 1));
    return DateTime(last.year, last.month);
  }

  bool get _compact =>
      widget.ledger.period.end.difference(widget.ledger.period.start).inDays <=
      14;

  @override
  void initState() {
    super.initState();
    _month = DateTime(widget.month.year, widget.month.month);
    _focusAfterLayout();
  }

  @override
  void didUpdateWidget(covariant PlanningCashflowCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.month.year != widget.month.year ||
        oldWidget.month.month != widget.month.month) {
      _month = DateTime(widget.month.year, widget.month.month);
    }
    _focusAfterLayout();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _clampMonth() {
    if (_month.isBefore(_periodFirstMonth)) _month = _periodFirstMonth;
    if (_month.isAfter(_periodLastMonth)) _month = _periodLastMonth;
  }

  void _shiftMonth(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    if (widget.onMonthChanged != null) {
      widget.onMonthChanged!(next);
      return;
    }
    setState(() {
      _month = next;
      _clampMonth();
    });
    _focusAfterLayout();
  }

  bool get _canShiftMonth => widget.onMonthChanged != null;

  List<DateTime> get _days {
    if (_compact) {
      final days = <DateTime>[];
      for (
        var day = widget.ledger.period.start;
        day.isBefore(widget.ledger.period.end);
        day = DateTime(day.year, day.month, day.day + 1)
      ) {
        days.add(DateTime(day.year, day.month, day.day));
      }
      return days;
    }
    final days = <DateTime>[];
    for (
      var day = DateTime(_month.year, _month.month, 1);
      day.month == _month.month;
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      if (!widget.ledger.period.contains(day)) continue;
      days.add(DateTime(day.year, day.month, day.day));
    }
    return days;
  }

  void _focusAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final days = _days;
      if (days.isEmpty) return;
      var index = days.indexWhere((day) => _sameDay(day, widget.today));
      if (index < 0) index = 0;
      final viewport = _scroll.position.viewportDimension;
      final target = index * _dayWidth - (viewport - _dayWidth) / 2;
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(target.clamp(0.0, max));
    });
  }

  void _openDay(DateTime day) {
    final snapshot = widget.ledger.days[day];
    final entries = [
      for (final entry in widget.ledger.entries)
        if (entry.start != null &&
            !day.isBefore(entry.start!) &&
            !day.isAfter(entry.end ?? entry.start!))
          entry,
    ];
    showLedgerModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _PlanningDaySheet(
        day: day,
        snapshot: snapshot,
        entries: entries,
        ledger: widget.ledger,
        onEntryTap: (entry) {
          Navigator.of(sheetContext).pop();
          widget.onEntryTap(entry);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = _days;
    if (days.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          '这个区间没有可展示的日期。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        const SizedBox(height: 10),
        _legend(context),
        const SizedBox(height: 8),
        _timeline(context, days),
        if (widget.ledger.undatedEntries.isNotEmpty) ...[
          const SizedBox(height: 10),
          _undated(context),
        ],
        const SizedBox(height: 8),
        Text(
          '色带起点是计划标识色 · 灰色仅表示已完成 · 黄色仅表示未完成',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    if (!widget.showContainer) return content;
    return LedgerGlassCard(
      child: Padding(padding: const EdgeInsets.all(16), child: content),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final title = _compact
        ? '${_md(widget.ledger.period.start)}–'
              '${_md(widget.ledger.period.end.subtract(const Duration(days: 1)))}'
        : '${_month.year}年${_month.month}月';
    final budget =
        widget.ledger.budgetOn(widget.today) ??
        widget.ledger.days.values
            .map((day) => day.budgetCents)
            .whereType<int>()
            .firstOrNull;
    return Row(
      children: [
        if (!_compact) ...[
          IconButton(
            key: const ValueKey('planning-calendar-prev'),
            tooltip: '上个月',
            visualDensity: VisualDensity.compact,
            onPressed: _canShiftMonth || _month.isAfter(_periodFirstMonth)
                ? () => _shiftMonth(-1)
                : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 20),
          ),
        ],
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (!_compact) ...[
          IconButton(
            key: const ValueKey('planning-calendar-next'),
            tooltip: '下个月',
            visualDensity: VisualDensity.compact,
            onPressed: _canShiftMonth || _month.isBefore(_periodLastMonth)
                ? () => _shiftMonth(1)
                : null,
            icon: const Icon(Icons.chevron_right_rounded, size: 20),
          ),
        ],
        const Spacer(),
        if (budget != null)
          Text(
            '日预算 ¥ ${_money(budget)}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }

  Widget _legend(BuildContext context) {
    final theme = Theme.of(context);
    Widget item(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        item(PlanningColors.completed, '已完成'),
        item(PlanningColors.unfinished, '未完成'),
        item(PlanningPalette.colorFor(0, theme.brightness), '计划独立色'),
      ],
    );
  }

  Widget _timeline(BuildContext context, List<DateTime> days) {
    final theme = Theme.of(context);
    final width = days.length * _dayWidth;
    final laneEntries = [
      for (final entry in widget.ledger.entries)
        if (!entry.undated && _intersects(entry, days)) entry,
    ];
    final todayIndex = days.indexWhere((day) => _sameDay(day, widget.today));
    final lanesHeight = laneEntries.length * _laneHeight;

    return Container(
      key: const ValueKey('planning-calendar-card'),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        borderRadius: context.ledgerShapes.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _dateRow(context, days, todayIndex),
              _daySummaryRow(context, days, todayIndex),
              SizedBox(
                height: lanesHeight + 10,
                child: Stack(
                  children: [
                    if (todayIndex >= 0)
                      Positioned(
                        left: todayIndex * _dayWidth,
                        top: 0,
                        bottom: 0,
                        width: _dayWidth,
                        child: IgnorePointer(
                          child: Container(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.035,
                            ),
                          ),
                        ),
                      ),
                    for (final (index, entry) in laneEntries.indexed)
                      _lane(context, entry, days, index),
                    if (todayIndex >= 0)
                      Positioned(
                        left: todayIndex * _dayWidth + _dayWidth / 2,
                        top: 0,
                        bottom: 0,
                        width: 1,
                        child: IgnorePointer(
                          child: Container(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.22,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dateRow(BuildContext context, List<DateTime> days, int todayIndex) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          for (final (index, day) in days.indexed)
            SizedBox(
              width: _dayWidth,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 25,
                    height: 23,
                    alignment: Alignment.center,
                    decoration: index == todayIndex
                        ? BoxDecoration(
                            color: theme.colorScheme.onSurface,
                            borderRadius: context.ledgerShapes.circular(8),
                          )
                        : null,
                    child: Text(
                      '${day.day}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: index == todayIndex
                            ? theme.colorScheme.surface
                            : theme.colorScheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Text(
                    _weekday(day),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: context.ledgerType(9),
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _daySummaryRow(
    BuildContext context,
    List<DateTime> days,
    int todayIndex,
  ) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      child: Row(
        children: [
          for (final (index, day) in days.indexed)
            SizedBox(
              width: _dayWidth,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: KeyedSubtree(
                  key: ValueKey('planning-day:${_ymd(day)}'),
                  child: _DayCell(
                    snapshot: widget.ledger.days[day],
                    isToday: index == todayIndex,
                    onTap: () => _openDay(day),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _lane(
    BuildContext context,
    PlanningEntry entry,
    List<DateTime> days,
    int laneIndex,
  ) {
    final theme = Theme.of(context);
    final first = days.first;
    final last = days.last;
    final start = entry.start!;
    final end = entry.end ?? start;
    final clippedStart = start.isBefore(first) ? first : start;
    final clippedEnd = end.isAfter(last) ? last : end;
    final startIndex = days.indexWhere((day) => !day.isBefore(clippedStart));
    final endIndex = days.lastIndexWhere((day) => !day.isAfter(clippedEnd));
    if (startIndex < 0 || endIndex < startIndex) return const SizedBox.shrink();
    final span = endIndex - startIndex + 1;
    final color = _entryColor(entry, theme);
    final completed = entry.status == PlanningEntryStatus.completed;
    final unfinished = entry.status == PlanningEntryStatus.unfinished;
    final background = completed
        ? PlanningColors.completedSurface
        : unfinished
        ? PlanningColors.unfinishedSurface.withValues(alpha: 0.22)
        : color.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.30 : 0.17,
          );
    final border = completed
        ? PlanningColors.completedBorder
        : unfinished
        ? PlanningColors.unfinished.withValues(alpha: 0.32)
        : color.withValues(alpha: 0.42);
    final foreground = completed
        ? theme.colorScheme.onSurfaceVariant
        : unfinished
        ? PlanningColors.unfinishedText
        : color;

    return Positioned(
      left: startIndex * _dayWidth + 3,
      top: laneIndex * _laneHeight + 5,
      width: span * _dayWidth - 6,
      height: 23,
      child: Tooltip(
        message: '${entry.title}\n${entry.tag.label} · ${entry.meta}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('planning-bar:${entry.id}'),
            onTap: () => widget.onEntryTap(entry),
            borderRadius: context.ledgerShapes.circular(7),
            child: Ink(
              decoration: BoxDecoration(
                color: background,
                borderRadius: context.ledgerShapes.circular(7),
                border: Border.all(color: border),
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: 7,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: completed
                              ? PlanningColors.completed
                              : unfinished
                              ? PlanningColors.unfinished
                              : color,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    left: 18,
                    right: span >= 3 ? 54 : 6,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: context.ledgerType(9.2),
                          fontWeight: FontWeight.w600,
                          color: foreground,
                        ),
                      ),
                    ),
                  ),
                  if (span >= 12)
                    Positioned.fill(
                      left: 54,
                      right: 54,
                      child: Center(
                        child: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: context.ledgerType(9),
                            fontWeight: FontWeight.w500,
                            color: foreground.withValues(alpha: 0.55),
                          ),
                        ),
                      ),
                    ),
                  if (span >= 3)
                    Positioned(
                      right: 7,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: Text(
                          entry.plainAmount
                              ? '¥${_compactMoney(entry.amountCents)}'
                              : '${entry.inflow ? '+' : '−'}¥${_compactMoney(entry.amountCents)}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: context.ledgerType(8.5),
                            color: foreground.withValues(alpha: 0.75),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _undated(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '未排期',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final entry in widget.ledger.undatedEntries)
              ActionChip(
                key: ValueKey('planning-undated:${entry.id}'),
                avatar: CircleAvatar(
                  backgroundColor: _entryColor(entry, theme),
                  radius: 4,
                ),
                label: Text(entry.title),
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onEntryTap(entry),
              ),
          ],
        ),
      ],
    );
  }

  bool _intersects(PlanningEntry entry, List<DateTime> days) {
    final start = entry.start;
    if (start == null) return false;
    final end = entry.end ?? start;
    return !end.isBefore(days.first) && !start.isAfter(days.last);
  }

  Color _entryColor(PlanningEntry entry, ThemeData theme) {
    return switch (entry.status) {
      PlanningEntryStatus.completed => PlanningColors.completed,
      PlanningEntryStatus.unfinished => PlanningColors.unfinished,
      _ => PlanningPalette.colorFor(
        widget.ledger.colorSeeds[entry.id] ?? 0,
        theme.brightness,
      ),
    };
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.snapshot,
    required this.isToday,
    required this.onTap,
  });

  final PlanningDaySnapshot? snapshot;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snap = snapshot;
    if (snap == null || !snap.hasActivity) {
      return _shell(
        context,
        child: Text(
          '—',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
        ),
      );
    }
    final status = snap.status;
    final over = status == PlanningDayStatus.over;
    final under = status == PlanningDayStatus.under;
    final color = over
        ? PlanningColors.over
        : under
        ? PlanningColors.under
        : theme.colorScheme.onSurfaceVariant;
    final main = snap.netCents == 0
        ? '¥0'
        : '${snap.netCents > 0 ? '+' : '−'}¥${_compactMoney(snap.netCents.abs())}';
    final sub = switch (status) {
      PlanningDayStatus.over => '超额 ¥${_compactMoney(snap.overCents ?? 0)}',
      PlanningDayStatus.under =>
        isToday
            ? '剩余 ¥${_compactMoney(snap.remainingCents ?? snap.budgetCents ?? 0)}'
            : snap.netCents >= 0
            ? '预算内'
            : '结余 ¥${_compactMoney(snap.remainingCents ?? 0)}',
      PlanningDayStatus.none => snap.budgetCents == null ? '未设预算' : '预算内',
    };
    return GestureDetector(
      onTap: onTap,
      child: _shell(
        context,
        color: over
            ? PlanningColors.over.withValues(alpha: 0.12)
            : under
            ? PlanningColors.under.withValues(alpha: 0.11)
            : null,
        border: isToday
            ? Border.all(color: theme.colorScheme.onSurface, width: 1.2)
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (snap.forecast)
              Text(
                '预计',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: context.ledgerType(7),
                  height: 1.0,
                  color: color.withValues(alpha: 0.8),
                ),
              ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                main,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: context.ledgerType(10),
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                sub,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: context.ledgerType(8.2),
                  height: 1.1,
                  color: color.withValues(alpha: 0.9),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shell(
    BuildContext context, {
    required Widget child,
    Color? color,
    Border? border,
  }) {
    final theme = Theme.of(context);
    return Container(
      height: 45,
      margin: const EdgeInsets.only(top: 2, bottom: 2),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color:
            color ??
            theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.32),
        borderRadius: context.ledgerShapes.circular(9),
        border: border,
      ),
      child: child,
    );
  }
}

class _PlanningDaySheet extends StatelessWidget {
  const _PlanningDaySheet({
    required this.day,
    required this.snapshot,
    required this.entries,
    required this.ledger,
    required this.onEntryTap,
  });

  final DateTime day;
  final PlanningDaySnapshot? snapshot;
  final List<PlanningEntry> entries;
  final PlanningLedger ledger;
  final ValueChanged<PlanningEntry> onEntryTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snap = snapshot;
    final status = snap?.status ?? PlanningDayStatus.none;
    final over = status == PlanningDayStatus.over;
    final under = status == PlanningDayStatus.under;
    final color = over
        ? PlanningColors.over
        : under
        ? PlanningColors.under
        : theme.colorScheme.onSurfaceVariant;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${day.month}月${day.day}日 · ${_weekday(day)}',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    snap == null || !snap.hasActivity
                        ? '当天没有收支'
                        : '净 ${snap.forecast ? '预计 ' : ''}'
                              '${snap.netCents < 0 ? '−' : '+'}¥'
                              '${_money(snap.netCents.abs())}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (snap?.budgetCents != null)
                  Text(
                    '日预算 ¥ ${_money(snap!.budgetCents!)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            if (snap != null &&
                snap.hasActivity &&
                snap.budgetCents != null) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.11),
                  borderRadius: context.ledgerShapes.circular(8),
                ),
                child: Text(
                  over
                      ? '超额 ¥ ${_money(snap.overCents ?? 0)}'
                      : snap.netCents < 0
                      ? '结余 ¥ ${_money(snap.remainingCents ?? 0)}'
                      : '预算内',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (entries.isEmpty)
              Text(
                '当天没有计划色带。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final entry in entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 4,
                    height: 32,
                    decoration: BoxDecoration(
                      color: switch (entry.status) {
                        PlanningEntryStatus.completed =>
                          PlanningColors.completed,
                        PlanningEntryStatus.unfinished =>
                          PlanningColors.unfinished,
                        _ => PlanningPalette.colorFor(
                          ledger.colorSeeds[entry.id] ?? 0,
                          theme.brightness,
                        ),
                      },
                      borderRadius: context.ledgerShapes.circular(4),
                    ),
                  ),
                  title: Text(entry.title),
                  subtitle: Text('${entry.tag.label} · ${entry.meta}'),
                  trailing: Text(
                    '${entry.inflow ? '+' : '−'}¥ ${_money(entry.amountCents)}',
                    style: theme.textTheme.labelLarge,
                  ),
                  onTap: () => onEntryTap(entry),
                ),
          ],
        ),
      ),
    );
  }
}

String _weekday(DateTime value) =>
    const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][value.weekday - 1];

String _md(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';

String _ymd(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _compactMoney(int cents) {
  final magnitude = cents.abs();
  final yuan = magnitude ~/ 100;
  final fraction = magnitude % 100;
  final body = fraction == 0
      ? _group(yuan)
      : '${_group(yuan)}.${fraction.toString().padLeft(2, '0')}';
  return body;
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

String _money(int cents) =>
    '${cents < 0 ? '-' : ''}'
    '${_compactMoney(cents)}';
