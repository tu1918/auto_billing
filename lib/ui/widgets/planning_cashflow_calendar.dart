// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../planning/planning_ledger.dart';
import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_glass_card.dart';

/// 规划页的三种视图。
///
/// [list] 按天列清单：日期在左、收支在右，计划排在日期下面；
/// [multiDay] 是横向多日时间轴：日期是列，计划是行；
/// [calendar] 是月历：日期下面只放净收支，再往下排计划色带。
enum PlanningCalendarView {
  list('列表'),
  multiDay('多日'),
  calendar('日历');

  const PlanningCalendarView(this.label);

  final String label;
}

/// 收支日历：三种视图共用同一份计划与每日汇总。
///
/// 同一个计划在三种视图里都是同一条连续色带，色带用计划自己的颜色；
/// 列表与多日把收支分开摆，日历只在日期下面放净收支。
/// 三个视图由标题行右侧那颗按钮循环切换，不再展开下拉菜单。
final class PlanningCashflowCalendar extends StatefulWidget {
  const PlanningCashflowCalendar({
    super.key,
    required this.ledger,
    required this.month,
    required this.today,
    required this.onEntryTap,
    this.onMonthChanged,
    this.showContainer = false,
    this.initialView = PlanningCalendarView.multiDay,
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
  static const double _calendarLaneHeight = 20;

  final ScrollController _scroll = ScrollController();
  late DateTime _month;
  late PlanningCalendarView _view;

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
  ({int income, int expense, int planCount}) _aggregate(
    Iterable<DateTime> days,
  ) {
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
    final budget =
        widget.ledger.budgetOn(widget.today) ??
        widget.ledger.days.values
            .map((day) => day.budgetCents)
            .whereType<int>()
            .firstOrNull;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        const SizedBox(height: 10),
        _monthNav(context),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _legend(context)),
            if (budget != null)
              Text(
                '日预算 ¥ ${_money(budget)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _body(context),
        if (widget.ledger.undatedEntries.isNotEmpty) ...[
          const SizedBox(height: 10),
          _undated(context),
        ],
      ],
    );
    if (!widget.showContainer) return content;
    return LedgerGlassCard(
      child: Padding(padding: const EdgeInsets.all(16), child: content),
    );
  }

  /// 标题行：左边不再摆日期，右侧只留一颗视图切换按钮。
  ///
  /// 日期的范围由页面顶上的时间范围选择器负责说清；图里再写一遍
  /// 只会和它重复。区间跨月时翻月控件移到图的上沿（见 [_monthNav]）。
  Widget _header(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: _viewSwitchButton(context),
    );
  }

  /// 三个视图的切换收成一颗按钮：点一下就切到下一个视图。
  ///
  /// 不再展开下拉菜单；图标跟着当前视图走，tooltip 说明下一个视图是什么。
  Widget _viewSwitchButton(BuildContext context) {
    final theme = Theme.of(context);
    final next = _nextView;
    final icon = switch (_view) {
      PlanningCalendarView.list => Icons.view_list_rounded,
      PlanningCalendarView.multiDay => Icons.view_week_rounded,
      PlanningCalendarView.calendar => Icons.calendar_month_rounded,
    };
    return Tooltip(
      // tooltip 直接写「切换到日历」：按钮只有一个，说明它干什么就够。
      message: '切换到日历',
      child: InkWell(
        key: const ValueKey('planning-calendar-view-switch'),
        onTap: () {
          setState(() => _view = next);
          _focusAfterLayout();
        },
        borderRadius: context.ledgerShapes.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.72, end: 1).animate(
                  CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
                ),
                child: child,
              ),
            ),
            child: Icon(
              icon,
              key: ValueKey('planning-view-icon-${_view.name}'),
              size: 20,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  /// 下一个视图；循环顺序是列表 → 多日 → 日历 → 列表。
  PlanningCalendarView get _nextView {
    final values = PlanningCalendarView.values;
    return values[(values.indexOf(_view) + 1) % values.length];
  }

  /// 区间跨月时才需要翻月：控件放在图的上沿右侧。
  ///
  /// 单月区间没有翻月的必要，也不必再摆一遍月份字样。
  Widget _monthNav(BuildContext context) {
    if (_compact) return const SizedBox.shrink();
    final first = _periodFirstMonth;
    final last = _periodLastMonth;
    if (first.year == last.year && first.month == last.month) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final canPrev = _canShiftMonth || _month.isAfter(first);
    final canNext = _canShiftMonth || _month.isBefore(last);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          IconButton(
            key: const ValueKey('planning-calendar-prev'),
            tooltip: '上个月',
            visualDensity: VisualDensity.compact,
            onPressed: canPrev ? () => _shiftMonth(-1) : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 20),
          ),
          Text(
            '${_month.year}年${_month.month}月',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          IconButton(
            key: const ValueKey('planning-calendar-next'),
            tooltip: '下个月',
            visualDensity: VisualDensity.compact,
            onPressed: canNext ? () => _shiftMonth(1) : null,
            icon: const Icon(Icons.chevron_right_rounded, size: 20),
          ),
        ],
      ),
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
        item(theme.colorScheme.error, '逾期未完成'),
        item(PlanningPalette.colorFor(0, theme.brightness), '计划独立色'),
      ],
    );
  }

  Widget _body(BuildContext context) {
    return switch (_view) {
      PlanningCalendarView.list => _dayList(context),
      PlanningCalendarView.multiDay => _dayTimeline(context),
      PlanningCalendarView.calendar => _monthGrid(context),
    };
  }

  /// 多日：横向时间轴，日期是列，计划是行。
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

  /// 列表：一天一组，日期在左、收支在右，日期下面排这一天的计划。
  ///
  /// 只列有计划的日期；跨天的计划在它覆盖的每一天里各出现一次，
  /// 同一条计划用同一种颜色。预算额度没有到期日，
  /// 不算某一天的计划，只在列表顶上列一次。
  Widget _dayList(BuildContext context) {
    final theme = Theme.of(context);
    final days = _days.where(_hasListContent).toList();
    final budgets = [
      for (final entry in widget.ledger.entries)
        if (entry.source is BudgetEntrySource) entry,
    ];
    if (days.isEmpty && budgets.isEmpty) {
      return Text(
        '这个区间没有计划。',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return Column(
      key: const ValueKey('planning-calendar-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (budgets.isNotEmpty) _listBudgets(context, budgets),
        for (final day in days) _listDay(context, day),
      ],
    );
  }

  /// 预算额度覆盖整个区间：只列一次，不在每一天里重复。
  Widget _listBudgets(BuildContext context, List<PlanningEntry> budgets) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('planning-calendar-list-budgets'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '预算 · 覆盖整个区间，只列一次',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          for (final entry in budgets) _listPlanRow(context, entry),
        ],
      ),
    );
  }

  /// 列表只看有计划的日期；只有流水没有计划的日子不占行。
  bool _hasListContent(DateTime day) => _plansOn(day).isNotEmpty;

  /// 某一天的计划：预算额度没有到期日，不算这一天的计划。
  List<PlanningEntry> _plansOn(DateTime day) => [
    for (final entry in widget.ledger.entriesOn(day))
      if (entry.source is! BudgetEntrySource) entry,
  ];

  Widget _listDay(BuildContext context, DateTime day) {
    final theme = Theme.of(context);
    final snapshot = widget.ledger.days[day];
    final entries = _plansOn(day);
    final isToday = _sameDay(day, widget.today);
    final income = snapshot?.incomeCents ?? 0;
    final expense = snapshot?.expenseCents ?? 0;
    return Container(
      key: ValueKey('planning-calendar-day:${_ymd(day)}'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('planning-calendar-day-head:${_ymd(day)}'),
            onTap: () => _openDay(day),
            borderRadius: context.ledgerShapes.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      _listDateText(day),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isToday ? theme.colorScheme.primary : null,
                      ),
                    ),
                  ),
                  if (snapshot?.forecast == true)
                    Text(
                      ' 预计',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: income == 0 && expense == 0
                          ? Text(
                              '无收支',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.6),
                              ),
                            )
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: _amountPair(context, income, expense),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (entries.isNotEmpty) const SizedBox(height: 4),
          for (final entry in entries) _listPlanRow(context, entry, day),
        ],
      ),
    );
  }

  /// 列表里的日期字样；跨年的日子带上年份。
  String _listDateText(DateTime day) {
    final year = day.year == widget.today.year ? '' : '${day.year}年';
    return '$year${day.month}月${day.day}日 – ${_weekday(day)}';
  }

  Widget _listPlanRow(
    BuildContext context,
    PlanningEntry entry, [
    DateTime? day,
  ]) {
    final theme = Theme.of(context);
    final color = _entryColor(entry, theme);
    return InkWell(
      key: ValueKey('planning-list-plan:${entry.id}'),
      onTap: () => widget.onEntryTap(entry),
      borderRadius: context.ledgerShapes.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 18,
              decoration: BoxDecoration(
                color: color,
                borderRadius: context.ledgerShapes.circular(2),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              entry.tag.label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              day == null
                  ? _entryAmountText(entry)
                  : _entryAmountTextForDay(entry, day),
              style: theme.textTheme.labelLarge?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 日历：月历网格。日期下面只放净收支，再往下排这一周的计划色带。
  ///
  /// 净收支沿用列表与多日里的收 / 支颜色：正数用收入色，负数用支出色。
  /// 同一个计划在这一周里只画一条色带；跨到上一周 / 下一周的那一头不收圆角，
  /// 上下两段接起来仍是同一条。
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
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: _amountPair(context, total.income, total.expense),
                  ),
                ),
              ),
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
                    for (final label in const [
                      '一',
                      '二',
                      '三',
                      '四',
                      '五',
                      '六',
                      '日',
                    ])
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
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _calendarWeek(
                      context,
                      days.sublist(row * 7, row * 7 + 7),
                      cellWidth,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _calendarWeek(
    BuildContext context,
    List<DateTime> week,
    double cellWidth,
  ) {
    final segments = _weekSegments(week);
    var laneCount = 0;
    for (final segment in segments) {
      if (segment.lane + 1 > laneCount) laneCount = segment.lane + 1;
    }
    return Column(
      key: ValueKey('planning-calendar-week:${_ymd(week.first)}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final day in week)
              SizedBox(width: cellWidth, child: _calendarCell(context, day)),
          ],
        ),
        if (laneCount > 0)
          SizedBox(
            height: laneCount * _calendarLaneHeight,
            child: Stack(
              children: [
                for (final segment in segments)
                  _calendarBand(context, segment, cellWidth),
              ],
            ),
          ),
      ],
    );
  }

  /// 一周里的色带分段：每条计划占一行（lane），同一周里跨几天的计划只画一条。
  List<_WeekSegment> _weekSegments(List<DateTime> week) {
    final first = week.first;
    final last = week.last;
    final entries = widget.ledger.entriesBetween(first, last).toList()
      ..sort((a, b) {
        final byStart = _clippedStart(
          a,
          first,
        ).compareTo(_clippedStart(b, first));
        if (byStart != 0) return byStart;
        final byEnd = _clippedEnd(b, last).compareTo(_clippedEnd(a, last));
        if (byEnd != 0) return byEnd;
        return a.id.compareTo(b.id);
      });
    final laneEnds = <int>[];
    final segments = <_WeekSegment>[];
    for (final entry in entries) {
      // 同一条计划的金额分段共用一行：切断只断色带，不断行。
      var lane = -1;
      for (final band in entry.bands) {
        final bandStart = dateOnly(band.start);
        final bandEnd = dateOnly(band.end ?? last);
        final clippedStart = bandStart.isBefore(first) ? first : bandStart;
        final clippedEnd = bandEnd.isAfter(last) ? last : bandEnd;
        final startIndex = week.indexWhere(
          (day) => !day.isBefore(clippedStart),
        );
        final endIndex = week.lastIndexWhere((day) => !day.isAfter(clippedEnd));
        if (startIndex < 0 || endIndex < startIndex) continue;
        if (lane < 0) {
          final free = laneEnds.indexWhere((laneEnd) => laneEnd < startIndex);
          if (free < 0) {
            laneEnds.add(endIndex);
            lane = laneEnds.length - 1;
          } else {
            laneEnds[free] = endIndex;
            lane = free;
          }
        } else {
          if (laneEnds[lane] < endIndex) laneEnds[lane] = endIndex;
        }
        segments.add(
          _WeekSegment(
            entry: entry,
            startIndex: startIndex,
            endIndex: endIndex,
            lane: lane,
            continuesBefore: bandStart.isBefore(first),
            continuesAfter: band.end == null ? true : bandEnd.isAfter(last),
          ),
        );
      }
    }
    return segments;
  }

  DateTime _clippedStart(PlanningEntry entry, DateTime first) {
    final start = dateOnly(entry.start!);
    return start.isBefore(first) ? first : start;
  }

  DateTime _clippedEnd(PlanningEntry entry, DateTime last) {
    final end = dateOnly(entry.end ?? last);
    return end.isAfter(last) ? last : end;
  }

  Widget _calendarBand(
    BuildContext context,
    _WeekSegment segment,
    double cellWidth,
  ) {
    final theme = Theme.of(context);
    final entry = segment.entry;
    final style = _bandStyle(entry, theme);
    // 只占一格的色带把两侧留白收紧，标题才放得下三个字。
    final span = segment.endIndex - segment.startIndex + 1;
    final inset = span == 1 ? 2.0 : 3.0;
    final left =
        segment.startIndex * cellWidth + (segment.continuesBefore ? 0 : inset);
    final right =
        (segment.endIndex + 1) * cellWidth -
        (segment.continuesAfter ? 0 : inset);
    // 跨周的那一头不收圆角，上下两段接起来仍是同一条。
    final corners = context.ledgerShapes.circular(6);
    final radius = BorderRadius.horizontal(
      left: segment.continuesBefore ? Radius.zero : corners.topLeft,
      right: segment.continuesAfter ? Radius.zero : corners.topRight,
    );
    return Positioned(
      left: left,
      top: segment.lane * _calendarLaneHeight + 2,
      width: right - left,
      height: _calendarLaneHeight - 4,
      child: Tooltip(
        message: '${entry.title}\n${entry.tag.label} · ${entry.meta}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('planning-bar:${entry.id}'),
            onTap: () => widget.onEntryTap(entry),
            borderRadius: radius,
            child: Ink(
              decoration: BoxDecoration(
                color: style.background,
                borderRadius: radius,
                border: Border.all(color: style.border),
              ),
              child: Row(
                children: [
                  SizedBox(width: span == 1 ? 5 : 7),
                  Expanded(
                    child: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: context.ledgerType(span == 1 ? 8.5 : 9),
                        fontWeight: FontWeight.w600,
                        color: style.foreground,
                      ),
                    ),
                  ),
                  SizedBox(width: span == 1 ? 3 : 5),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _calendarCell(BuildContext context, DateTime day) {
    final theme = Theme.of(context);
    final snapshot = widget.ledger.days[day];
    final outside = day.month != _month.month;
    final isToday = _sameDay(day, widget.today);
    return GestureDetector(
      key: ValueKey('planning-calendar-cell:${_ymd(day)}'),
      onTap: () => _openDay(day),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        decoration: BoxDecoration(
          color: isToday
              ? theme.colorScheme.primary.withValues(alpha: 0.08)
              : theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.3,
                ),
          borderRadius: context.ledgerShapes.circular(9),
          border: isToday
              ? Border.all(color: theme.colorScheme.primary, width: 1.1)
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${day.day}',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: context.ledgerType(11),
                fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                color: outside
                    ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4)
                    : theme.colorScheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            _cellNet(context, snapshot?.netCents ?? 0, outside),
          ],
        ),
      ),
    );
  }

  /// 日期下面的净收支：正数用收入色，负数用支出色，没有金额时只留一个点。
  Widget _cellNet(BuildContext context, int netCents, bool muted) {
    final theme = Theme.of(context);
    if (netCents == 0) {
      return Text(
        '·',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: context.ledgerType(8),
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
        ),
      );
    }
    final color = netCents > 0
        ? theme.colorScheme.primary
        : theme.colorScheme.error;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '${netCents > 0 ? '+' : '−'}¥${_compactMoney(netCents.abs())}',
        maxLines: 1,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: context.ledgerType(8.6),
          height: 1.15,
          fontWeight: FontWeight.w600,
          color: muted ? color.withValues(alpha: 0.4) : color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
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
    final style = _bandStyle(entry, theme);

    // 金额分段：同色同一行，金额变化当天切断成下一段。
    final pieces = <Widget>[];
    final bands = entry.bands;
    for (var i = 0; i < bands.length; i++) {
      final band = bands[i];
      final bandEnd = band.end ?? last;
      final clippedStart = band.start.isBefore(first) ? first : band.start;
      final clippedEnd = bandEnd.isAfter(last) ? last : bandEnd;
      final startIndex = days.indexWhere((day) => !day.isBefore(clippedStart));
      final endIndex = days.lastIndexWhere((day) => !day.isAfter(clippedEnd));
      if (startIndex < 0 || endIndex < startIndex) continue;
      final span = endIndex - startIndex + 1;
      // 切断处收 2px 缝，肉眼能看出金额在这天变了。
      final gapLeft = i > 0 ? 2.0 : 0.0;
      final gapRight = band.end != null || i < bands.length - 1 ? 2.0 : 0.0;
      pieces.add(
        Positioned(
          left: startIndex * _dayWidth + 3 + gapLeft,
          top: laneIndex * _laneHeight + 5,
          width: span * _dayWidth - 6 - gapLeft - gapRight,
          height: 23,
          child: Tooltip(
            message:
                '${entry.title}\n${entry.tag.label} · ${entry.meta}'
                '${bands.length > 1 ? '\n这一段 ¥${_compactMoney(band.amountCents)}' : ''}',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: i == 0
                    ? ValueKey('planning-bar:${entry.id}')
                    : ValueKey('planning-bar:${entry.id}:$i'),
                onTap: () => widget.onEntryTap(entry),
                borderRadius: context.ledgerShapes.circular(7),
                child: Ink(
                  decoration: BoxDecoration(
                    color: style.background,
                    borderRadius: context.ledgerShapes.circular(7),
                    border: Border.all(color: style.border),
                  ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        left: 10,
                        right: span >= 3 ? 40 : 6,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            i == 0 ? entry.title : '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: context.ledgerType(9.2),
                              fontWeight: FontWeight.w600,
                              color: style.foreground,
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
                              bands.length > 1
                                  ? '¥${_compactMoney(band.amountCents)}'
                                  : _entryAmountText(entry),
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: context.ledgerType(8.5),
                                color: style.foreground.withValues(alpha: 0.75),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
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
        ),
      );
    }
    if (pieces.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      width: days.length * _dayWidth,
      height: (laneIndex + 1) * _laneHeight + 10,
      child: Stack(children: pieces),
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
    // 长期条目（end 为空）一直延伸到视图末尾。
    final end = entry.end ?? days.last;
    return !end.isBefore(days.first) && !start.isAfter(days.last);
  }

  Color _entryColor(PlanningEntry entry, ThemeData theme) {
    return switch (entry.status) {
      PlanningEntryStatus.completed => PlanningColors.completed,
      // 逾期未完成统一用警告色，不再用黄色。
      PlanningEntryStatus.unfinished => theme.colorScheme.error,
      _ => PlanningPalette.colorFor(
        widget.ledger.colorSeeds[entry.id] ?? 0,
        theme.brightness,
      ),
    };
  }

  /// 色带的底色、描边与文字色；多日与日历共用同一套。
  _BandStyle _bandStyle(PlanningEntry entry, ThemeData theme) {
    final color = _entryColor(entry, theme);
    final completed = entry.status == PlanningEntryStatus.completed;
    return _BandStyle(
      background: completed
          ? PlanningColors.completedSurface
          : color.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.30 : 0.17,
            ),
      border: completed
          ? PlanningColors.completedBorder
          : color.withValues(alpha: 0.42),
      foreground: completed ? theme.colorScheme.onSurfaceVariant : color,
    );
  }

  /// 计划金额：预算额度是上限，不加正负号。
  /// 列表按天展示时，债务 / 债权行显示当天那一段的金额。
  String _entryAmountTextForDay(PlanningEntry entry, DateTime day) {
    final amount = entry.amountOn(day);
    if (amount == null) return _entryAmountText(entry);
    return entry.plainAmount
        ? '¥${_compactMoney(amount)}'
        : '${entry.inflow ? '+' : '−'}¥${_compactMoney(amount)}';
  }

  String _entryAmountText(PlanningEntry entry) => entry.plainAmount
      ? '¥${_compactMoney(entry.amountCents)}'
      : '${entry.inflow ? '+' : '−'}¥${_compactMoney(entry.amountCents)}';
}

/// 一条计划在日历某一周里的分段。
class _WeekSegment {
  const _WeekSegment({
    required this.entry,
    required this.startIndex,
    required this.endIndex,
    required this.lane,
    required this.continuesBefore,
    required this.continuesAfter,
  });

  final PlanningEntry entry;

  /// 在这一周里的起止列（含）。
  final int startIndex;
  final int endIndex;

  /// 占用第几行色带。
  final int lane;

  /// 计划从上一周延续过来 / 还要延续到下一周。
  final bool continuesBefore;
  final bool continuesAfter;
}

/// 一条色带的三种颜色。
class _BandStyle {
  const _BandStyle({
    required this.background,
    required this.border,
    required this.foreground,
  });

  final Color background;
  final Color border;
  final Color foreground;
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
                          theme.colorScheme.error,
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
