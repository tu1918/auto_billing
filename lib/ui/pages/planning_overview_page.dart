import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/budget.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/report.dart';
import '../theme/ledger_theme.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_help_tip.dart';
import 'planning_page.dart';

/// 规划页的时间口径。所有区间都是左闭右开；
/// 自定义日期选择器里的结束日含当天，存入状态前统一加一天。
enum _PlanningRange { week, month, year, nextMonth, custom }

/// 规划页：预算、收支预测与收支日历。
///
/// 规划是「计划」的口径，与报表（已发生）的报表页签分开；
/// 两者共用类目与周期，但互不混算。
final class PlanningOverviewPage extends StatefulWidget {
  const PlanningOverviewPage({
    super.key,
    required this.session,
    this.onChanged,
    this.accountTrackingEnabled = true,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;

  @override
  State<PlanningOverviewPage> createState() => _PlanningOverviewPageState();
}

class _PlanningOverviewPageState extends State<PlanningOverviewPage> {
  _PlanningRange _range = _PlanningRange.week;
  DateTimeRange? _customRange;

  ReportPeriod get _period {
    final now = widget.session.now;
    return switch (_range) {
      _PlanningRange.week => ReportPeriod.covering(now, ReportPeriodUnit.week),
      _PlanningRange.month => ReportPeriod.covering(
        now,
        ReportPeriodUnit.month,
      ),
      _PlanningRange.year => ReportPeriod.covering(now, ReportPeriodUnit.year),
      _PlanningRange.nextMonth => ReportPeriod.covering(
        DateTime(now.year, now.month + 1, 1),
        ReportPeriodUnit.month,
      ),
      _PlanningRange.custom => ReportPeriod(
        unit: ReportPeriodUnit.day,
        start: _customRange!.start,
        end: _customRange!.end,
      ),
    };
  }

  Future<void> _selectRange(_PlanningRange value) async {
    if (value != _PlanningRange.custom) {
      setState(() {
        _range = value;
        _customRange = null;
      });
      return;
    }
    final now = widget.session.now;
    final first = _customRange?.start ?? DateTime(now.year, now.month, now.day);
    final last =
        _customRange?.end.subtract(const Duration(days: 1)) ??
        DateTime(now.year, now.month, now.day).add(const Duration(days: 29));
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10, 12, 31),
      initialDateRange: DateTimeRange(start: first, end: last),
      helpText: '自定义区间（结束日含当天）',
    );
    if (picked == null) return;
    setState(() {
      _customRange = DateTimeRange(
        start: picked.start,
        end: picked.end.add(const Duration(days: 1)),
      );
      _range = _PlanningRange.custom;
    });
  }

  Future<void> _addBudget() async {
    final input = await showBudgetEntryDialog(
      context,
      view: widget.session.view,
    );
    if (input == null) return;
    await BudgetUseCase(session: widget.session)
        .create(
          direction: input.direction,
          period: input.period,
          scope: input.scope,
          allocatedCents: input.allocatedCents,
          categoryId: input.categoryId,
          anchorDate: widget.session.now,
          periodInterval: input.periodInterval,
          customPeriod: input.customPeriod,
        )
        .then((_) => widget.onChanged?.call());
  }

  Future<void> _editBudget(BudgetEnvelope envelope) async {
    final input = await showBudgetReviseDialog(
      context,
      initialCents: envelope.allocatedCents,
      initialRolloverPolicy: envelope.rolloverPolicy,
    );
    if (input == null) return;
    await BudgetUseCase(session: widget.session)
        .revise(
          planId: envelope.planId,
          effectiveFrom: widget.session.now,
          allocatedCents: input.allocatedCents,
          rolloverPolicy: input.rolloverPolicy,
        )
        .then((_) => widget.onChanged?.call());
  }

  @override
  Widget build(BuildContext context) {
    final period = _period;
    final forecast = widget.session.forecast(period.start, period.end);
    final budget = widget.session.budgetForRange(period.start, period.end);
    final net = forecast.expectedIncomeCents - forecast.expectedExpenseCents;
    final pendingConfirm = widget.session.planning.flows
        .where((flow) => flow.state == FutureFlowState.overdue)
        .length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 168),
      children: [
        _RangeSelector(
          selected: _range,
          period: period,
          onSelect: _selectRange,
        ),
        const SizedBox(height: 12),
        _BudgetCard(
          budget: budget,
          session: widget.session,
          onAdd: _addBudget,
          onEdit: _editBudget,
        ),
        const SizedBox(height: 20),
        _PlanningCard(
          forecast: forecast,
          net: net,
          pendingConfirm: pendingConfirm,
          onManage: _openPlanning,
        ),
        const SizedBox(height: 20),
        _PlanningCalendar(period: period, flows: widget.session.planning.flows),
      ],
    );
  }

  void _openPlanning() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlanningPage(
          session: widget.session,
          onChanged: widget.onChanged,
          accountTrackingEnabled: widget.accountTrackingEnabled,
        ),
      ),
    );
  }
}

final class _RangeSelector extends StatelessWidget {
  const _RangeSelector({
    required this.selected,
    required this.period,
    required this.onSelect,
  });

  final _PlanningRange selected;
  final ReportPeriod period;
  final Future<void> Function(_PlanningRange) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const items = [
      (_PlanningRange.week, '本周'),
      (_PlanningRange.month, '本月'),
      (_PlanningRange.year, '今年'),
      (_PlanningRange.nextMonth, '次月'),
      (_PlanningRange.custom, '自定义'),
    ];
    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (value, label) in items) ...[
              if (value != _PlanningRange.week) const SizedBox(width: 6),
              ChoiceChip(
                key: ValueKey('planning-range-${value.name}'),
                label: Text(
                  value == _PlanningRange.custom && selected == value
                      ? _dateLabel(period)
                      : label,
                ),
                selected: selected == value,
                // 右端不包含在区间里：选中自定义时用空心态强调半开边界。
                selectedColor: value == _PlanningRange.custom
                    ? Colors.transparent
                    : null,
                backgroundColor: value == _PlanningRange.custom
                    ? Colors.transparent
                    : null,
                side: value == _PlanningRange.custom
                    ? BorderSide(
                        color: theme.colorScheme.primary,
                        width: selected == value ? 1.4 : 1,
                      )
                    : null,
                labelStyle: theme.textTheme.labelMedium?.copyWith(
                  color: selected == value
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  fontWeight: selected == value
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
                onSelected: (_) => onSelect(value),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    required this.budget,
    required this.session,
    required this.onAdd,
    required this.onEdit,
  });

  final BudgetView budget;
  final LedgerSession session;
  final Future<void> Function() onAdd;
  final Future<void> Function(BudgetEnvelope) onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final envelopes = budget.envelopes;
    final categoryNames = {
      for (final node in session.view.categories.nodes) node.id: node.name,
    };
    final overspent = [
      for (final envelope in envelopes)
        if (envelope.availableCents < 0) envelope,
    ];
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('预算', style: theme.textTheme.titleMedium)),
                IconButton(
                  key: const ValueKey('plan-add-budget'),
                  tooltip: envelopes.isEmpty ? '添加预算' : '添加预算',
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (envelopes.isEmpty)
              Text(
                '还没有预算。按日、周、月、季、年设额度，可按总计或类目。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              if (overspent.isNotEmpty)
                Padding(
                  key: const ValueKey('budget-overspent-alert'),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          overspent.length == 1
                              ? '有 1 条预算已超支'
                              : '有 ${overspent.length} 条预算已超支',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final (index, envelope) in envelopes.indexed) ...[
                if (index > 0) const SizedBox(height: 12),
                InkWell(
                  key: ValueKey(
                    'budget-row:${envelope.planId}:'
                    '${envelope.periodStart.microsecondsSinceEpoch}',
                  ),
                  onTap: () => onEdit(envelope),
                  borderRadius: BorderRadius.all(
                    context.ledgerShapes.circular(10).topLeft,
                  ),
                  child: _EnvelopeRow(
                    envelope: envelope,
                    categoryName: envelope.categoryId == null
                        ? null
                        : categoryNames[envelope.categoryId!],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _EnvelopeRow extends StatelessWidget {
  const _EnvelopeRow({required this.envelope, this.categoryName});

  final BudgetEnvelope envelope;
  final String? categoryName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final category = envelope.scope == BudgetScope.category
        ? categoryName ?? '类目预算'
        : '总计';
    final progress = envelope.allocatedCents <= 0
        ? 0.0
        : (envelope.actualCents / envelope.allocatedCents).clamp(0.0, 1.0);
    final over = envelope.actualCents > envelope.allocatedCents;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_directionName(envelope.direction)} · '
                  '${_periodLabel(envelope)} · $category',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '¥ ${Money(envelope.actualCents)}'
                ' / ¥ ${Money(envelope.effectiveAllocatedCents)}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: over
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: context.ledgerShapes.circular(3),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              color: over ? theme.colorScheme.error : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanningCard extends StatelessWidget {
  const _PlanningCard({
    required this.forecast,
    required this.net,
    required this.pendingConfirm,
    required this.onManage,
  });

  final ForecastView forecast;
  final int net;
  final int pendingConfirm;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget cell(String label, int cents, Color? color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          Text(
            '¥ ${Money(cents)}',
            style: theme.textTheme.titleMedium?.copyWith(
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    key: const ValueKey('planning-overview-title'),
                    '规划',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                LedgerHelpTip(
                  message:
                      '净收支 = 预计收入 − 预计支出。只统计收支类计划；'
                      '资金转移和归还本金不进净收支，归还利息会分别计入收入/支出。',
                ),
                IconButton(
                  key: const ValueKey('plan-open-planning'),
                  tooltip: '管理规划',
                  onPressed: onManage,
                  icon: const Icon(Icons.event_repeat_outlined),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _NetMetric(
                    cents: net,
                    color: net >= 0
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.error,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                cell(
                  '预计收入',
                  forecast.expectedIncomeCents,
                  theme.colorScheme.primary,
                ),
                const SizedBox(width: 12),
                cell(
                  '预计支出',
                  forecast.expectedExpenseCents,
                  theme.colorScheme.error,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '资金转移 ¥ ${Money(forecast.expectedTransferCents)} · '
              '归还本金 ¥ ${Money(forecast.expectedRepaymentCents)}\n'
              '日期未定：收入 ¥ ${Money(forecast.unplacedIncomeCents)} / '
              '支出 ¥ ${Money(forecast.unplacedExpenseCents)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (pendingConfirm > 0) ...[
              const SizedBox(height: 8),
              Text(
                '$pendingConfirm 笔期次待确认',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NetMetric extends StatelessWidget {
  const _NetMetric({required this.cents, required this.color});

  final int cents;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('净收支', style: theme.textTheme.bodySmall),
        Text(
          '¥ ${Money(cents)}',
          style: theme.textTheme.headlineSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final class _PlanningCalendar extends StatelessWidget {
  const _PlanningCalendar({required this.period, required this.flows});

  final ReportPeriod period;
  final List<FutureFlow> flows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final events = _calendarEvents(flows, period);
    final unknown = [
      for (final flow in flows)
        if (_open(flow.state) && _scheduledAt(flow.spec) == null) flow,
    ];
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('收支日历', style: theme.textTheme.titleMedium),
                ),
                LedgerHelpTip(
                  message:
                      '支出按窗口首日、收入按末日落点，和预测口径一致；'
                      '未排期项目放在日期未定。',
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (events.isEmpty && unknown.isEmpty)
              Text(
                '这个区间没有已排期或未排期的规划',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              for (final (index, event) in events.indexed) ...[
                if (index > 0) const SizedBox(height: 10),
                _CalendarRow(event: event),
              ],
              if (unknown.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  '日期未定 · ${unknown.length} 笔',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                for (final flow in unknown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _CalendarRow(
                      event: _PlanningCalendarEvent(
                        date: null,
                        flow: flow,
                        remainingCents: flow.remainingCents,
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _CalendarRow extends StatelessWidget {
  const _CalendarRow({required this.event});

  final _PlanningCalendarEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = event.flow.spec;
    final neutral = spec.kind == PlanKind.transfer || spec.kind.isAdvance;
    final income = spec.direction == PlanDirection.inflow;
    final color = neutral
        ? theme.colorScheme.onSurfaceVariant
        : income
        ? theme.colorScheme.primary
        : theme.colorScheme.error;
    final tag = switch (event.flow.state) {
      FutureFlowState.overdue => '待确认',
      FutureFlowState.partiallySettled => '部分结清',
      _ => spec.commitment == CommitmentKind.committed ? '已承诺' : '预计',
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 74,
          child: Text(
            event.date == null ? '未排期' : _dayLabel(event.date!),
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
                spec.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 2),
              Text(
                switch (spec.kind) {
                  PlanKind.transfer => '转移 · $tag',
                  PlanKind.receivable || PlanKind.payable => '归还 · $tag',
                  _ => tag,
                },
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${income && !neutral
              ? '+'
              : !income && !neutral
              ? '-'
              : ''} '
          '¥ ${Money(event.remainingCents)}',
          style: theme.textTheme.labelLarge?.copyWith(
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final class _PlanningCalendarEvent {
  const _PlanningCalendarEvent({
    required this.flow,
    required this.remainingCents,
    this.date,
  });

  final FutureFlow flow;
  final int remainingCents;
  final DateTime? date;
}

const _calendarOpenStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

bool _open(FutureFlowState state) => _calendarOpenStates.contains(state);

DateTime? _scheduledAt(PlannedFlowSpec spec) =>
    spec.expectedAt ?? spec.expectedWindow?.from;

List<_PlanningCalendarEvent> _calendarEvents(
  List<FutureFlow> flows,
  ReportPeriod period,
) {
  final events = <_PlanningCalendarEvent>[];
  for (final flow in flows) {
    if (!_open(flow.state)) continue;
    final spec = flow.spec;
    final remaining = flow.remainingCents;
    if (remaining <= 0) continue;
    final first = spec.expectedAt ?? spec.expectedWindow?.from;
    final last = spec.expectedAt ?? spec.expectedWindow?.to;
    if (first == null || last == null) continue;
    final date = spec.direction == PlanDirection.inflow ? last : first;
    if (!period.contains(date)) continue;
    events.add(
      _PlanningCalendarEvent(flow: flow, remainingCents: remaining, date: date),
    );
  }
  events.sort((a, b) {
    final byDate = (a.date ?? a.flow.spec.expectedAt ?? DateTime(1970))
        .compareTo(b.date ?? b.flow.spec.expectedAt ?? DateTime(1970));
    if (byDate != 0) return byDate;
    return a.flow.spec.id.compareTo(b.flow.spec.id);
  });
  return events;
}

String _dateLabel(ReportPeriod period) {
  final last = period.end.subtract(const Duration(days: 1));
  final start = '${period.start.month}/${period.start.day}';
  final end = '${last.month}/${last.day}';
  if (period.start.year == last.year) return '$start–$end';
  return '${period.start.year} $start–${last.year} $end';
}

String _dayLabel(DateTime date) {
  final now = DateTime.now();
  if (date.year == now.year) return '${date.month}/${date.day}';
  return '${date.year}/${date.month}/${date.day}';
}

String _periodLabel(BudgetEnvelope envelope) {
  final unitName = switch (envelope.period) {
    BudgetPeriodUnit.day => '日',
    BudgetPeriodUnit.week => '周',
    BudgetPeriodUnit.month => '月',
    BudgetPeriodUnit.quarter => '季',
    BudgetPeriodUnit.year => '年',
  };
  final name = envelope.periodInterval == 1
      ? unitName
      : '${envelope.periodInterval}$unitName';
  final start = envelope.periodStart;
  final last = envelope.periodEnd.subtract(const Duration(days: 1));
  return '$name ${start.month}/${start.day}–${last.month}/${last.day}';
}

String _directionName(PlanDirection direction) =>
    direction == PlanDirection.inflow ? '收入' : '支出';
