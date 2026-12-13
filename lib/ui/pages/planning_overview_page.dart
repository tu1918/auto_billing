import 'dart:async';

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/budget.dart';
import '../../application/usecases/plan.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/rolling_forecast_view.dart';
import '../../domain/rules/report.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/glass_effect.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_help_tip.dart';
import 'plan_detail_page.dart';
import 'planning_page.dart';
import '../widgets/plan_entry_dialog.dart';

/// 规划页的时间口径。所有区间都是左闭右开；
/// 自定义日期选择器里的结束日含当天，存入状态前统一加一天。
enum PlanningRange { week, month, year, nextMonth, custom }

/// 由首页顶栏与规划页共同持有的时间区间。
ReportPeriod planningReportPeriod({
  required DateTime now,
  required PlanningRange range,
  DateTimeRange? customRange,
}) {
  return switch (range) {
    PlanningRange.week => ReportPeriod.covering(now, ReportPeriodUnit.week),
    PlanningRange.month => ReportPeriod.covering(now, ReportPeriodUnit.month),
    PlanningRange.year => ReportPeriod.covering(now, ReportPeriodUnit.year),
    PlanningRange.nextMonth => ReportPeriod.covering(
      DateTime(now.year, now.month + 1, 1),
      ReportPeriodUnit.month,
    ),
    PlanningRange.custom => ReportPeriod(
      unit: ReportPeriodUnit.day,
      start: customRange!.start,
      end: customRange.end,
    ),
  };
}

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
    this.range,
    this.customRange,
    this.onRangeChanged,
    this.showInlineRangeSelector = true,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;

  /// 首页顶栏持有区间时传入；为空时保留组件内的兜底状态。
  final PlanningRange? range;
  final DateTimeRange? customRange;
  final void Function(PlanningRange range, DateTimeRange? customRange)?
  onRangeChanged;
  final bool showInlineRangeSelector;

  @override
  State<PlanningOverviewPage> createState() => _PlanningOverviewPageState();
}

class _PlanningOverviewPageState extends State<PlanningOverviewPage> {
  bool _busy = false;

  /// 没有外部状态（例如直接预览本页）时的兜底区间。
  PlanningRange _localRange = PlanningRange.week;
  DateTimeRange? _localCustomRange;

  PlanningRange get _range => widget.range ?? _localRange;
  DateTimeRange? get _customRange => widget.customRange ?? _localCustomRange;

  ReportPeriod get _period => planningReportPeriod(
    now: widget.session.now,
    range: _range,
    customRange: _customRange,
  );

  Future<void> _selectRange(PlanningRange value, DateTimeRange? custom) async {
    if (widget.onRangeChanged != null) {
      widget.onRangeChanged!(value, custom);
      return;
    }
    setState(() {
      _localRange = value;
      _localCustomRange = custom;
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
          rolloverPolicy: input.rolloverPolicy,
          dailyPacingEnabled: input.dailyPacingEnabled,
        )
        .then((_) => widget.onChanged?.call());
  }

  Future<void> _editBudget(BudgetEnvelope envelope) async {
    final input = await showBudgetReviseDialog(
      context,
      initialCents: envelope.allocatedCents,
      initialRolloverPolicy: envelope.rolloverPolicy,
      initialDailyPacingEnabled: envelope.dailyPacingEnabled,
    );
    if (input == null) return;
    await BudgetUseCase(session: widget.session)
        .revise(
          planId: envelope.planId,
          effectiveFrom: widget.session.now,
          allocatedCents: input.allocatedCents,
          rolloverPolicy: input.rolloverPolicy,
          dailyPacingEnabled: input.dailyPacingEnabled,
        )
        .then((_) => widget.onChanged?.call());
  }

  Future<void> _addPlan() async {
    final input = await showPlanEntryDialog(context, now: widget.session.now);
    if (input == null) return;
    setState(() => _busy = true);
    try {
      await PlanUseCase(session: widget.session)
          .create(input.spec, initialSavedCents: input.initialSavedCents);
      widget.onChanged?.call();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final period = _period;
    final forecast = widget.session.forecast(period.start, period.end);
    final budget = widget.session.budgetForRange(period.start, period.end);
    final today = DateTime(
      widget.session.now.year,
      widget.session.now.month,
      widget.session.now.day,
    );
    // 现金池预测只能从「现在的余额」走时间线；这里复用共用区间的终点，
    // 不再维护第二个 30/90/365 窗口。
    final forecastDays = period.end.difference(today).inDays;
    final rolling = widget.session.rollingForecast(
      days: forecastDays <= 0 ? 1 : forecastDays,
    );
    final net = forecast.expectedIncomeCents - forecast.expectedExpenseCents;
    final pendingConfirm = widget.session.planning.flows
        .where((flow) => flow.state == FutureFlowState.overdue)
        .length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 168),
      children: [
        _ForecastCard(
          rolling: rolling,
          incomeLinkedEnvelopes: [
            for (final envelope in widget.session.budgetNow.envelopes)
              if (envelope.incomeLinked &&
                  envelope.direction == PlanDirection.outflow &&
                  envelope.scope == BudgetScope.total)
                envelope,
          ],
        ),
        const SizedBox(height: 20),
        if (widget.showInlineRangeSelector) ...[
          PlanningRangeSelector(
            selected: _range,
            period: period,
            now: widget.session.now,
            onSelected: _selectRange,
          ),
          const SizedBox(height: 12),
        ],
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
        const SizedBox(height: 20),
        Text('专项目标', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        _SpecialPlanSection(
          rolling: rolling,
          items: [
            for (final item in widget.session.unifiedPlans)
              if (item case SpecialPlanItem(:final summary)) summary,
          ],
          onOpen: (summary) => Navigator.of(context)
              .push(
                MaterialPageRoute<void>(
                  builder: (_) => PlanDetailPage(
                    session: widget.session,
                    planId: summary.plan.id,
                    onChanged: widget.onChanged,
                    accountTrackingEnabled: widget.accountTrackingEnabled,
                  ),
                ),
              )
              .then((_) {
                if (mounted) setState(() {});
              }),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('plan-add'),
          onPressed: _busy ? null : _addPlan,
          icon: const Icon(Icons.flag_outlined),
          label: const Text('新建专项目标'),
        ),
        const SizedBox(height: 20),
        _PlanningCalendar(
          period: period,
          flows: widget.session.planning.flows,
          today: widget.session.now,
        ),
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

final class PlanningRangeSelector extends StatelessWidget {
  const PlanningRangeSelector({
    super.key,
    required this.selected,
    required this.period,
    required this.now,
    required this.onSelected,
  });

  final PlanningRange selected;
  final ReportPeriod period;
  final DateTime now;
  final Future<void> Function(PlanningRange range, DateTimeRange? customRange)
  onSelected;

  String get _label => switch (selected) {
    PlanningRange.week => '本周',
    PlanningRange.month => '本月',
    PlanningRange.year => '今年',
    PlanningRange.nextMonth => '次月',
    PlanningRange.custom => _dateLabel(period),
  };

  Future<void> _select(BuildContext dialogContext, PlanningRange value) async {
    if (value != PlanningRange.custom) {
      await onSelected(value, null);
      return;
    }
    final today = DateTime(now.year, now.month, now.day);
    final first = selected == PlanningRange.custom ? period.start : today;
    final last = selected == PlanningRange.custom
        ? period.end.subtract(const Duration(days: 1))
        : today.add(const Duration(days: 29));
    // 对话框走根 Navigator Overlay，不会继承页面里的材质 Scope；
    // 显式把当前档位与强度带进弹层，日期网格才能保持液态玻璃。
    final glassMode = GlassEffectScope.notifierOf(dialogContext);
    final glassStrength = LiquidGlassStrengthScope.notifierOf(dialogContext);
    final picked = await showLedgerDialog<DateTimeRange>(
      context: dialogContext,
      builder: (_) {
        Widget dialog = _PlanningRangePickerDialog(
          initialStart: first,
          initialEnd: last,
          firstDate: DateTime(now.year - 5),
          lastDate: DateTime(now.year + 10, 12, 31),
        );
        if (glassStrength != null) {
          dialog = LiquidGlassStrengthScope(
            notifier: glassStrength,
            child: dialog,
          );
        }
        if (glassMode != null) {
          dialog = GlassEffectScope(notifier: glassMode, child: dialog);
        }
        return dialog;
      },
    );
    if (picked == null) return;
    await onSelected(
      PlanningRange.custom,
      DateTimeRange(
        start: picked.start,
        end: picked.end.add(const Duration(days: 1)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const items = [
      (PlanningRange.week, '本周'),
      (PlanningRange.month, '本月'),
      (PlanningRange.year, '今年'),
      (PlanningRange.nextMonth, '次月'),
      (PlanningRange.custom, '自定义'),
    ];
    return LedgerPopupMenu<PlanningRange>(
      key: const ValueKey('planning-range-selector'),
      initialValue: selected,
      offset: const Offset(0, 10),
      constraints: const BoxConstraints(minWidth: 172, maxWidth: 236),
      onSelected: (value) {
        unawaited(_select(context, value));
      },
      itemBuilder: (context) => [
        for (final (value, label) in items)
          PopupMenuItem(
            key: ValueKey('planning-range-${value.name}'),
            value: value,
            child: Row(
              children: [
                Expanded(child: Text(label)),
                if (value == selected)
                  Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 180),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 21,
              color: theme.colorScheme.onSurface,
            ),
          ],
        ),
      ),
    );
  }
}

/// 自定义区间弹层：日期网格本身直接使用 liquid_glass_widgets 的玻璃表面。
class _PlanningRangePickerDialog extends StatefulWidget {
  const _PlanningRangePickerDialog({
    required this.initialStart,
    required this.initialEnd,
    required this.firstDate,
    required this.lastDate,
  });

  final DateTime initialStart;
  final DateTime initialEnd;
  final DateTime firstDate;
  final DateTime lastDate;

  @override
  State<_PlanningRangePickerDialog> createState() =>
      _PlanningRangePickerDialogState();
}

class _PlanningRangePickerDialogState
    extends State<_PlanningRangePickerDialog> {
  late DateTime _start = DateTime(
    widget.initialStart.year,
    widget.initialStart.month,
    widget.initialStart.day,
  );
  late DateTime _end = DateTime(
    widget.initialEnd.year,
    widget.initialEnd.month,
    widget.initialEnd.day,
  );
  bool _selectingStart = true;

  static const _monthNames = [
    '一月',
    '二月',
    '三月',
    '四月',
    '五月',
    '六月',
    '七月',
    '八月',
    '九月',
    '十月',
    '十一月',
    '十二月',
  ];
  static const _weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

  void _pick(DateTime value) {
    final date = DateTime(value.year, value.month, value.day);
    setState(() {
      if (_selectingStart) {
        _start = date;
        if (date.isAfter(_end)) _end = date;
        _selectingStart = false;
      } else {
        _end = date;
        if (date.isBefore(_start)) _start = date;
      }
    });
  }

  LiquidGlassSettings? _settings(BuildContext context) =>
      ledgerUsesLiquidGlass(context)
      ? ledgerGlassSettingsOf(
          context,
          tint: Theme.of(context).colorScheme.surfaceContainerLow,
        )
      : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final liquid = ledgerUsesLiquidGlass(context);
    final settings = _settings(context);
    final pickerKey = ValueKey(
      'planning-date-picker-${_selectingStart ? 'start' : 'end'}-'
      '${_selectingStart ? _start : _end}',
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: GlassContainer.card(
        useOwnLayer: true,
        settings: settings,
        quality: liquid ? ledgerGlassQualityOf(context) : null,
        surfaceStyle: ledgerGlassButtonStyleOf(context),
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('自定义区间', style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                '${_dateText(_start)} 至 ${_dateText(_end)}（结束日含当天）',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              LedgerSegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('开始')),
                  ButtonSegment(value: false, label: Text('结束')),
                ],
                selected: {_selectingStart},
                onSelectionChanged: (selection) =>
                    setState(() => _selectingStart = selection.single),
              ),
              const SizedBox(height: 14),
              GlassDatePicker.graphical(
                key: pickerKey,
                initialDateTime: _selectingStart ? _start : _end,
                minimumDate: widget.firstDate,
                maximumDate: widget.lastDate,
                onDateTimeChanged: _pick,
                tintColor: theme.colorScheme.primary,
                firstDayOfWeek: 1,
                monthNames: _monthNames,
                weekdayNames: _weekdayNames,
                settings: settings,
                quality: liquid ? ledgerGlassQualityOf(context) : null,
                surfaceStyle: ledgerGlassButtonStyleOf(context),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: LedgerGlassButton(
                      onPressed: () => Navigator.of(context).pop(),
                      height: 42,
                      variant: LedgerGlassButtonVariant.transparent,
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LedgerGlassButton(
                      onPressed: !_end.isBefore(_start)
                          ? () => Navigator.of(context)
                                .pop(DateTimeRange(start: _start, end: _end))
                          : null,
                      height: 42,
                      child: const Text('确定'),
                    ),
                  ),
                ],
              ),
              if (!liquid) const SizedBox(height: 2),
            ],
          ),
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
          const SizedBox(height: 4),
          Text(
            '已承诺 ¥ ${Money(envelope.committedCents)} · '
            '预计 ¥ ${Money(envelope.forecastCents)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (envelope.reservedForPlansCents > 0)
            Text(
              '为专项目标预留 ¥ ${Money(envelope.reservedForPlansCents)} · '
              '实际可花 ¥ ${Money(envelope.spendableCents)}'
              '${envelope.dailyAvailableCents == null ? '' : ' · 今日 ¥ ${Money(envelope.dailyAvailableCents!)}'}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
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
                const LedgerHelpTip(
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

final class _PlanningCalendar extends StatefulWidget {
  const _PlanningCalendar({
    required this.period,
    required this.flows,
    required this.today,
  });

  final ReportPeriod period;
  final List<FutureFlow> flows;
  final DateTime today;

  @override
  State<_PlanningCalendar> createState() => _PlanningCalendarState();
}

final class _PlanningCalendarState extends State<_PlanningCalendar> {
  late DateTime _month = DateTime(
    widget.period.start.year,
    widget.period.start.month,
  );

  DateTime get _lastMonth => DateTime(
    widget.period.end.subtract(const Duration(days: 1)).year,
    widget.period.end.subtract(const Duration(days: 1)).month,
  );

  @override
  void didUpdateWidget(covariant _PlanningCalendar oldWidget) {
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
    final events = _calendarEvents(widget.flows, widget.period);
    final unknown = [
      for (final flow in widget.flows)
        if (_open(flow.state) && _scheduledAt(flow.spec) == null) flow,
    ];
    final firstMonth = DateTime(
      widget.period.start.year,
      widget.period.start.month,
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
                  child: Text('收支日历', style: theme.textTheme.titleMedium),
                ),
                const LedgerHelpTip(
                  message:
                      '支出按窗口首日、收入按末日落点，和预测口径一致；'
                      '未排期项目放在日期未定。',
                ),
              ],
            ),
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
              events: events,
              today: widget.today,
            ),
            const SizedBox(height: 14),
            if (events.isEmpty && unknown.isEmpty)
              Text(
                '这个区间暂无规划；日历仍然显示。',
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

/// 迷你月历：只做日期与流向标记；具体金额仍在下方的日程列表里。
class _CalendarGrid extends StatelessWidget {
  const _CalendarGrid({
    required this.month,
    required this.period,
    required this.events,
    required this.today,
  });

  final DateTime month;
  final ReportPeriod period;
  final List<_PlanningCalendarEvent> events;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime(this.today.year, this.today.month, this.today.day);
    final byDay = <int, List<_PlanningCalendarEvent>>{};
    for (final event in events) {
      final date = event.date;
      if (date == null) continue;
      if (date.year != month.year || date.month != month.month) continue;
      byDay.putIfAbsent(date.day, () => []).add(event);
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
      final dayEvents = byDay[day] ?? const [];
      final hasIncome = dayEvents.any(
        (event) => event.flow.spec.direction == PlanDirection.inflow,
      );
      final hasExpense = dayEvents.any(
        (event) =>
            event.flow.spec.direction != PlanDirection.inflow &&
            event.flow.spec.kind != PlanKind.transfer,
      );
      final hasTransfer = dayEvents.any(
        (event) => event.flow.spec.kind == PlanKind.transfer,
      );
      final isToday =
          date.year == today.year &&
          date.month == today.month &&
          date.day == today.day;
      final markerColors = [
        if (hasIncome) theme.colorScheme.primary,
        if (hasExpense) theme.colorScheme.error,
        if (hasTransfer) theme.colorScheme.onSurfaceVariant,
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

class _SpecialPlanSection extends StatefulWidget {
  const _SpecialPlanSection({
    required this.rolling,
    required this.items,
    required this.onOpen,
  });

  final RollingForecastView rolling;
  final List<PlanSummary> items;
  final ValueChanged<PlanSummary> onOpen;

  @override
  State<_SpecialPlanSection> createState() => _SpecialPlanSectionState();
}

class _SpecialPlanSectionState extends State<_SpecialPlanSection> {
  bool _showClosed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.items.isEmpty) {
      return LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '还没有专项目标。为旅行、采购或要攒的钱建一个，系统会算出每月要从日常预算留多少。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final active = [
      for (final item in widget.items)
        if (item.phase != PlanPhase.closed) item,
    ];
    final closed = [
      for (final item in widget.items)
        if (item.phase == PlanPhase.closed) item,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, summary) in active.indexed) ...[
          if (index > 0) const SizedBox(height: 12),
          _PlanCard(
            summary: summary,
            conclusion: widget.rolling.conclusionOf(summary.plan.id),
            onTap: () => widget.onOpen(summary),
          ),
        ],
        if (closed.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('plan-closed-toggle'),
            onPressed: () => setState(() => _showClosed = !_showClosed),
            icon: Icon(_showClosed ? Icons.expand_less : Icons.expand_more),
            label: Text('已结束（${closed.length}）'),
          ),
          if (_showClosed)
            for (final summary in closed) ...[
              const SizedBox(height: 8),
              _PlanCard(
                summary: summary,
                conclusion: widget.rolling.conclusionOf(summary.plan.id),
                onTap: () => widget.onOpen(summary),
              ),
            ],
        ],
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.summary,
    required this.onTap,
    this.conclusion,
  });

  final PlanSummary summary;
  final VoidCallback onTap;
  final PlanConclusion? conclusion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = summary.plan.spec;
    final funding = summary.funding;
    final isSaving = spec.targetDirection == PlanTargetDirection.inflow;
    final progress = _progress(summary);
    final endSuffix = summary.effectiveEndAt == null
        ? ' 起'
        : '–${_dateText(summary.effectiveEndAt!)}';
    final lines = <String>[
      if (isSaving && funding != null)
        '已攒 ¥ ${Money(funding.savedCents)} / 目标 ¥ ${Money(funding.needCents)}'
      else if (funding != null)
        '已留 ¥ ${Money(funding.savedCents)} / 需 ¥ ${Money(funding.needCents)}'
      else
        '预计支出 ¥ ${Money(summary.totalOutCents)}'
            '${spec.targetCents == null ? '' : ' / 上限 ¥ ${Money(spec.targetCents!)}'}',
      if (funding != null && funding.monthlyContributionCents > 0)
        '外部 ¥ ${Money(funding.externalCents)} · 日常月留 ¥ ${Money(funding.monthlyContributionCents)}'
      else if (funding != null)
        '外部已覆盖',
    ];
    return LedgerGlassCard(
      key: ValueKey('plan-card:${summary.plan.id}'),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(spec.title, style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    _phaseLabel(summary.phase),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: summary.phase == PlanPhase.expired
                          ? theme.colorScheme.error
                          : null,
                    ),
                  ),
                ],
              ),
              if (conclusion != null &&
                  conclusion!.status != PlanFeasibility.feasible)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _conclusionText(conclusion!),
                    key: ValueKey('plan-conclusion:${summary.plan.id}'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.error,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              if (summary.effectiveStartAt case final start?)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${_dateText(start)}$endSuffix',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: context.ledgerShapes.circular(2),
                child: LinearProgressIndicator(value: progress, minHeight: 6),
              ),
              const SizedBox(height: 8),
              for (final line in lines)
                Text(
                  line,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  double _progress(PlanSummary summary) {
    final funding = summary.funding;
    final total = funding?.needCents ?? summary.plan.spec.targetCents;
    if (total == null || total <= 0) return 0;
    final done = funding != null
        ? funding.savedCents
        : summary.actualSpentCents;
    return (done / total).clamp(0.0, 1.0);
  }
}

String _conclusionText(
  PlanConclusion conclusion,
) => switch (conclusion.status) {
  PlanFeasibility.shortfall =>
    '缺口 ¥ ${Money(conclusion.shortfallCents)}'
        '${conclusion.shortfallAt == null ? '' : '（${_dateText(conclusion.shortfallAt!)}）'}',
  PlanFeasibility.conflict => '和其他规划抢钱',
  PlanFeasibility.baselineShortfall => '已承诺基线已见底',
  PlanFeasibility.feasible => '可行',
};

String _phaseLabel(PlanPhase phase) => switch (phase) {
  PlanPhase.upcoming => '即将开始',
  PlanPhase.active => '进行中',
  PlanPhase.expired => '已过期',
  PlanPhase.closed => '已结束',
};

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

/// 分配与滚动预测卡（spec 4.9 第 1 段）：
/// 统一滚动窗口、自由现金池、两档最低值、月留存合计与收入联动参考上限。
class _ForecastCard extends StatelessWidget {
  const _ForecastCard({
    required this.rolling,
    required this.incomeLinkedEnvelopes,
  });

  final RollingForecastView rolling;
  final List<BudgetEnvelope> incomeLinkedEnvelopes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tracking = rolling.accountTrackingEnabled;
    Widget cell(
      String label,
      int cents,
      DateTime? at, {
      bool highlight = false,
    }) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          Text.rich(
            TextSpan(
              text: '¥ ${Money(cents)}',
              children: [
                if (at != null)
                  TextSpan(
                    text: '（${_dateText(at)}）',
                    style: theme.textTheme.labelMedium,
                  ),
              ],
            ),
            style: theme.textTheme.titleMedium?.copyWith(
              color: highlight && cents < 0 ? theme.colorScheme.error : null,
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
                  child: Text('分配与滚动预测', style: theme.textTheme.bodyMedium),
                ),
                Text(
                  '${_dateText(rolling.from)} – ${_dateText(rolling.to)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (tracking) ...[
              Text.rich(
                TextSpan(
                  text: '自由现金池 ¥ ${Money(rolling.freePoolCents)}',
                  children: [
                    if (rolling.reservedSavedCents > 0)
                      TextSpan(
                        text: ' · 已留存 ¥ ${Money(rolling.reservedSavedCents)}',
                        style: theme.textTheme.labelMedium,
                      ),
                  ],
                ),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: rolling.freePoolCents < 0
                      ? theme.colorScheme.error
                      : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  cell(
                    '只算已承诺最低',
                    rolling.committedMinCents,
                    rolling.committedMinAt,
                  ),
                  const SizedBox(width: 12),
                  cell(
                    '全部计入最低',
                    rolling.allInMinCents,
                    rolling.allInMinAt,
                    highlight: true,
                  ),
                ],
              ),
            ],
            if (rolling.planMonthlySavingCents > 0) ...[
              const SizedBox(height: 10),
              Text(
                '专项目标月留合计 ¥ ${Money(rolling.planMonthlySavingCents)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (tracking && rolling.incomeMissing) ...[
              const SizedBox(height: 8),
              Text(
                '未录入收入计划，长周期结论仅供参考',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            for (final (index, envelope) in incomeLinkedEnvelopes.indexed) ...[
              if (index == 0) const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final reference = envelope.incomeLinkedReferenceCents;
                  return Text(
                    reference == null
                        ? '收入联动：请先录入收入计划'
                        : '收入联动参考上限 ¥ ${Money(reference)}（软约束）',
                    key: const ValueKey('income-linked-reference'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
