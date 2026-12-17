// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../planning/planning_ledger.dart';
import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_controls.dart';
import 'ledger_glass_card.dart';

/// 收支日历的展示粒度。
///
/// [day] 按天展示详情，[week] 按周聚合，[month] 按月铺开。
enum PlanningCalendarView {
  day('日'),
  week('周'),
  month('月');

  const PlanningCalendarView(this.label);

  final String label;
}

/// 收支日历：日期是列，第一行是当天净收支 × 日预算，下面每个计划一条
/// 连续色带。同一个计划跨多少天都只画一条，色带起点用计划自己的颜色。
///
/// 支持日 / 周 / 月三种粒度；「收起日期」把日期字样收起来，
/// 只留下金额与计划。
final class PlanningCashflowCalendar extends StatefulWidget {
  const PlanningCashflowCalendar({
    super.key,
    required this.ledger,
    required this.month,
    required this.today,
    required this.onEntryTap,
    this.onMonthChanged,
    this.showContainer = false,
    this.initialView = PlanningCalendarView.day,
  });

  final PlanningLedger ledger;

  /// 当前展示的月份；由页面持有，箭头切换后重建整页的区间与列表。
  final DateTime month;
  final DateTime today;
  final ValueChanged<PlanningEntry> onEntryTap;
  final ValueChanged<DateTime>? onMonthChanged;
  final bool showContainer;

  /// 初始粒度；页面重建后保留用户上次的选择。
  final PlanningCalendarView initialView;

  @override
  State<PlanningCashflowCalendar> createState() =>
      _PlanningCashflowCalendarState();
}

class _PlanningCashflowCalendarState extends State<PlanningCashflowCalendar> {
  static const double _dayWidth = 64;
  static const double _laneHeight = 30;

  final ScrollController _scroll = ScrollController();
  late DateTime _month;
  late PlanningCalendarView _view;

  /// 收起日期：只留金额与计划，日期字样折起来。
  bool _collapsed = false;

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
    _view = widget.initialView;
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

  /// 当前月份里的每一周，周一开头。
  List<DateTime> get _weekStarts {
    final first = DateTime(_month.year, _month.month, 1);
    final last = DateTime(_month.year, _month.month + 1, 0);
    final lastStart = last.subtract(Duration(days: last.weekday - 1));
    final starts = <DateTime>[];
    for (
      var start = first.subtract(Duration(days: first.weekday - 1));
      !start.isAfter(lastStart);
      start = start.add(const Duration(days: 7))
    ) {
      starts.add(start);
    }
    return starts;
  }

  /// 月视图的格子：从当月第一周的周一排到当月最后一周的周日。
  List<DateTime> get _monthGridDays {
    final starts = _weekStarts;
    if (starts.isEmpty) return const <DateTime>[];
    final first = starts.first;
    final last = starts.last.add(const Duration(days: 6));
    final days = <DateTime>[];
    for (
      var day = first;
      !day.isAfter(last);
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      days.add(day);
    }
    return days;
  }

  /// 若干天的金额与计划条数合计。
  ({int income, int expense, int planCount}) _aggregate(Iterable<DateTime> days) {
    var income = 0;
    var expense = 0;
    var planCount = 0;
    for (final day in days) {
      final snapshot = widget.ledger.days[day];
      if (snapshot != null) {
        income += snapshot.incomeCents;
        expense += snapshot.expenseCents;
      }
      planCount += widget.ledger.entriesOn(day).length;
    }
    return (income: income, expense: expense, planCount: planCount);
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
    final entries = widget.ledger.entriesOn(day);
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
        const SizedBox(height: 8),
        _viewSwitch(context),
        const SizedBox(height: 10),
        _legend(context),
        const SizedBox(height: 8),
        _body(context),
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
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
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
        TextButton.icon(
          key: const ValueKey('planning-calendar-collapse'),
          onPressed: () => setState(() => _collapsed = !_collapsed),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(
            _collapsed
                ? Icons.unfold_more_rounded
                : Icons.unfold_less_rounded,
            size: 16,
          ),
          label: Text(_collapsed ? '展开日期' : '收起日期'),
        ),
      ],
    );
  }

  Widget _viewSwitch(BuildContext context) {
    final theme = Theme.of(context);
    final budget =
        widget.ledger.budgetOn(widget.today) ??
        widget.ledger.days.values
            .map((day) => day.budgetCents)
            .whereType<int>()
            .firstOrNull;
    return Row(
      children: [
        SizedBox(
          width: 168,
          child: LedgerSegmentedButton<PlanningCalendarView>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: PlanningCalendarView.day,
                label: Text('日'),
              ),
              ButtonSegment(
                value: PlanningCalendarView.week,
                label: Text('周'),
              ),
              ButtonSegment(
                value: PlanningCalendarView.month,
                label: Text('月'),
              ),
            ],
            selected: {_view},
            onSelectionChanged: (selection) {
              if (selection.isEmpty) return;
              setState(() => _view = selection.first);
              _focusAfterLayout();
            },
          ),
        ),
        const SizedBox(width: 12),
        if (budget != null)
          Expanded(
            child: Text(
              '日预算 ¥ ${_money(budget)}',
              textAlign: TextAlign.end,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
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

  Widget _body(BuildContext context) {
    return switch (_view) {
      PlanningCalendarView.day => _dayTimeline(context),
      PlanningCalendarView.week => _weekAgenda(context),
      PlanningCalendarView.month => _monthGrid(context),
    };
  }

  /// 日粒度：横向时间轴，日期是列，计划是行。
  Widget _dayTimeline(BuildContext context) {
    final days = _days;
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
              if (!_collapsed) _dateRow(context, days, todayIndex),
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

  /// 周粒度：一个月拆成若干周，每周一张卡片，列出这一周每天的流水与计划。
  Widget _weekAgenda(BuildContext context) {
    final theme = Theme.of(context);
    final weeks = _weekStarts;
    return Column(
      key: const ValueKey('planning-calendar-weeks'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final weekStart in weeks) ...[
          _weekCard(context, weekStart),
          const SizedBox(height: 10),
        ],
        if (weeks.isEmpty)
          Text(
            '这个区间没有可展示的周。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _weekCard(BuildContext context, DateTime weekStart) {
    final theme = Theme.of(context);
    final days = [
      for (var offset = 0; offset < 7; offset++)
        DateTime(
          weekStart.year,
          weekStart.month,
          weekStart.day + offset,
        ),
    ];
    final total = _aggregate(days);
    final inMonth = days.where((day) => day.month == _month.month).length;
    return Container(
      key: ValueKey('planning-calendar-week:${_ymd(weekStart)}'),
      decoration: BoxDecoration(
        borderRadius: context.ledgerShapes.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    '${_md(weekStart)}–${_md(days.last)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '第 $inMonth 天在本月',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _amountPair(context, total.income, total.expense),
              ],
            ),
          ),
          for (final day in days) _agendaRow(context, day),
          _weekPlans(context, days),
        ],
      ),
    );
  }

  /// 本周计划：跨天的计划只列一次，不在每一天里重复。
  Widget _weekPlans(BuildContext context, List<DateTime> days) {
    final theme = Theme.of(context);
    final entries = widget.ledger.entriesBetween(days.first, days.last);
    if (entries.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '本周计划',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          _planChips(context, entries),
        ],
      ),
    );
  }

  Widget _agendaRow(BuildContext context, DateTime day) {
    final theme = Theme.of(context);
    final snapshot = widget.ledger.days[day];
    final outside = day.month != _month.month;
    final isToday = _sameDay(day, widget.today);
    final textColor = outside
        ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.45)
        : null;
    return Container(
      key: ValueKey('planning-calendar-agenda:${_ymd(day)}'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_collapsed)
            GestureDetector(
              onTap: () => _openDay(day),
              child: Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isToday
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.surfaceContainerHighest.withValues(
                          alpha: 0.4,
                        ),
                  borderRadius: context.ledgerShapes.circular(9),
                ),
                child: Text(
                  '${day.day}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: isToday
                        ? theme.colorScheme.surface
                        : textColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          if (!_collapsed) const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      _weekday(day),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: textColor ??
                            theme.colorScheme.onSurfaceVariant,
                        fontWeight: isToday ? FontWeight.w700 : null,
                      ),
                    ),
                    if (snapshot?.forecast == true)
                      Text(
                        ' 预计',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    const Spacer(),
                    _amountPair(
                      context,
                      snapshot?.incomeCents ?? 0,
                      snapshot?.expenseCents ?? 0,
                      muted: outside,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 一天里的计划：色点 + 标题 + 金额。
  Widget _planChips(BuildContext context, List<PlanningEntry> entries) {
    final theme = Theme.of(context);
    const limit = 3;
    final shown = entries.take(limit).toList();
    final rest = entries.length - shown.length;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final entry in shown)
          InkWell(
            key: ValueKey('planning-agenda-plan:${entry.id}'),
            onTap: () => widget.onEntryTap(entry),
            borderRadius: context.ledgerShapes.circular(7),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: _entryColor(entry, theme).withValues(alpha: 0.12),
                borderRadius: context.ledgerShapes.circular(7),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: _entryColor(entry, theme),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: context.ledgerType(10),
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    entry.plainAmount
                        ? '¥${_compactMoney(entry.amountCents)}'
                        : '${entry.inflow ? '+' : '−'}¥${_compactMoney(entry.amountCents)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: context.ledgerType(9.5),
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (rest > 0)
          Text(
            '还有 $rest 条',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  /// 月粒度：月历网格，一格一天。
  Widget _monthGrid(BuildContext context) {
    final theme = Theme.of(context);
    final days = _monthGridDays;
    final total = _aggregate(days);
    return Column(
      key: const ValueKey('planning-calendar-month'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
          child: Row(
            children: [
              Text(
                '本月合计',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              _amountPair(context, total.income, total.expense),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final cellWidth = constraints.maxWidth / 7;
            return Column(
              children: [
                Row(
                  children: [
                    for (final label in const ['一', '二', '三', '四', '五', '六', '日'])
                      SizedBox(
                        width: cellWidth,
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: context.ledgerType(9),
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (var row = 0; row * 7 < days.length; row++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        for (var column = 0; column < 7; column++)
                          SizedBox(
                            width: cellWidth,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: _monthCell(
                                context,
                                days[row * 7 + column],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _monthCell(BuildContext context, DateTime day) {
    final theme = Theme.of(context);
    final snapshot = widget.ledger.days[day];
    final entries = widget.ledger.entriesOn(day);
    final outside = day.month != _month.month;
    final isToday = _sameDay(day, widget.today);
    final income = snapshot?.incomeCents ?? 0;
    final expense = snapshot?.expenseCents ?? 0;
    return GestureDetector(
      key: ValueKey('planning-calendar-cell:${_ymd(day)}'),
      onTap: () => _openDay(day),
      child: Container(
        height: 62,
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        decoration: BoxDecoration(
          color: isToday
              ? theme.colorScheme.primary.withValues(alpha: 0.08)
              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: context.ledgerShapes.circular(9),
          border: isToday
              ? Border.all(color: theme.colorScheme.primary, width: 1.1)
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!_collapsed)
              Text(
                '${day.day}',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: context.ledgerType(9.5),
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                  color: outside
                      ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4)
                      : theme.colorScheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            const SizedBox(height: 2),
            _cellAmount(
              context,
              income,
              theme.colorScheme.primary,
              outside,
            ),
            _cellAmount(
              context,
              expense,
              theme.colorScheme.error,
              outside,
            ),
            if (entries.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final entry in entries.take(3))
                      Container(
                        width: 4,
                        height: 4,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: _entryColor(entry, theme),
                          shape: BoxShape.circle,
                        ),
                      ),
                    if (entries.length > 3)
                      Text(
                        '+',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: context.ledgerType(7),
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cellAmount(
    BuildContext context,
    int cents,
    Color color,
    bool muted,
  ) {
    final theme = Theme.of(context);
    if (cents == 0) {
      return Text(
        '·',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: context.ledgerType(8),
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
        ),
      );
    }
    return Text(
      '¥${_compactMoney(cents)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelSmall?.copyWith(
        fontSize: context.ledgerType(8.6),
        height: 1.15,
        color: muted
            ? color.withValues(alpha: 0.4)
            : color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  /// 收入与支出并排；两组金额一眼分开，不合并成净收支。
  Widget _amountPair(
    BuildContext context,
    int income,
    int expense, {
    bool muted = false,
  }) {
    final theme = Theme.of(context);
    Widget one(String label, int cents, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: muted
                ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5)
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 3),
        Text(
          '¥${_compactMoney(cents)}',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: context.ledgerType(10),
            fontWeight: FontWeight.w600,
            color: muted ? color.withValues(alpha: 0.5) : color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        one('收', income, theme.colorScheme.primary),
        const SizedBox(width: 10),
        one('支', expense, theme.colorScheme.error),
      ],
    );
  }

  Widget _dateRow(BuildContext context, List<DateTime> days, int todayIndex) {
    final theme = Theme.of(context);
    return SizedBox(
      key: const ValueKey('planning-calendar-dates'),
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
    final prefix = snap?.forecast == true ? '预计 ' : '';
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
                        : '$prefix收入 ¥ ${_money(snap.incomeCents)}'
                              ' · 支出 ¥ ${_money(snap.expenseCents)}',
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
    '${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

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
