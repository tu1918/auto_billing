import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/budget.dart';
import '../../application/usecases/plan_lifecycle.dart';
import '../../core/money.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/rolling_forecast_view.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../../domain/rules/report.dart';
import '../adapters/budget_entry_plan_adapter.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/glass_effect.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/planning_calendar_card.dart';
import 'expense_budget_editor_page.dart';
import 'plan_create_sheet.dart';
import 'plan_detail_page.dart';
import 'plan_editor_page.dart';
import 'recurring_event_editor_page.dart';

/// 规划页的时间口径。所有区间都是左闭右开；
/// 自定义日期选择器里的结束日含当天，存入状态前统一加一天。
enum PlanningRange { week, month, year, nextMonth, custom }

enum _PlanTypeFilter { all, saving, spending, closed }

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
    this.contentTopInset = 0,
    this.range,
    this.customRange,
    this.onRangeChanged,
    this.showInlineRangeSelector = true,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;
  final double contentTopInset;

  /// 首页顶栏持有区间时传入；为空时保留组件内的兜底状态。
  final PlanningRange? range;
  final DateTimeRange? customRange;
  final void Function(PlanningRange range, DateTimeRange? customRange)?
  onRangeChanged;
  final bool showInlineRangeSelector;

  @override
  State<PlanningOverviewPage> createState() => PlanningOverviewPageState();
}

class PlanningOverviewPageState extends State<PlanningOverviewPage> {
  /// 没有外部状态（例如直接预览本页）时的兜底区间。
  PlanningRange _localRange = PlanningRange.week;
  DateTimeRange? _localCustomRange;
  _PlanTypeFilter _planFilter = _PlanTypeFilter.all;
  String? _expandedPlanId;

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

  Future<void> _editBudget(BudgetEnvelope envelope) async {
    if (isUnifiedBudgetNode(widget.session, envelope.planId)) {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => ExpenseBudgetEditorPage(
            session: widget.session,
            initialPeriod: _period,
            nodeId: envelope.planId,
            onChanged: widget.onChanged,
          ),
        ),
      );
      if (changed == true && mounted) {
        setState(() {});
        widget.onChanged?.call();
      }
      return;
    }
    final input = await showBudgetReviseDialog(
      context,
      initialCents: envelope.allocatedCents,
      initialRolloverPolicy: envelope.rolloverPolicy,
      initialDailyPacingEnabled: envelope.dailyPacingEnabled,
      initialDailyPaceCents: envelope.dailyPaceCents,
    );
    if (input == null) return;
    try {
      if (isUnifiedBudgetNode(widget.session, envelope.planId)) {
        await reviseUnifiedBudgetFromEntry(
          session: widget.session,
          nodeId: envelope.planId,
          input: input,
        );
      } else {
        await BudgetUseCase(session: widget.session).revise(
          planId: envelope.planId,
          effectiveFrom: widget.session.now,
          allocatedCents: input.allocatedCents,
          rolloverPolicy: input.rolloverPolicy,
          dailyPacingEnabled: input.dailyPacingEnabled,
          dailyPaceCents: input.dailyPaceCents,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  /// 供首页底部托盘的「创建计划」按钮调用。
  Future<void> openPlanEditor() => _openPlanEditor();

  Future<void> _openPlanEditor() async {
    final kind = await showPlanCreateSheet(context);
    if (kind == null || !mounted) return;
    switch (kind) {
      case PlanCreateKind.expenseBudget:
        final created = await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => ExpenseBudgetEditorPage(
              session: widget.session,
              initialPeriod: _period,
              onChanged: widget.onChanged,
            ),
          ),
        );
        if (created == true && mounted) {
          setState(() {});
          widget.onChanged?.call();
        }
        return;
      case PlanCreateKind.recurringEvent:
        final created = await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => RecurringEventEditorPage(
              session: widget.session,
              initialPeriod: _period,
              onChanged: widget.onChanged,
            ),
          ),
        );
        if (created == true && mounted) {
          setState(() {});
          widget.onChanged?.call();
        }
        return;
      case PlanCreateKind.savingPlan:
        break;
    }
    final before = {for (final plan in widget.session.planning.plans) plan.id};
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PlanEditorPage(
          session: widget.session,
          initialPeriod: _period,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (created == true && mounted) {
      setState(() {});
      final added = widget.session.planning.plans
          .where((plan) => !before.contains(plan.id))
          .toList();
      if (added.isNotEmpty) {
        final planId = added.last.id;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('计划已保存。下一步可以安排资金，也可以暂时不安排。'),
            action: SnackBarAction(
              key: const ValueKey('plan-next-arrange'),
              label: '安排资金',
              onPressed: () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => PlanDetailPage(
                      session: widget.session,
                      planId: planId,
                      onChanged: widget.onChanged,
                    ),
                  ),
                );
              },
            ),
          ),
        );
      }
    }
  }

  Future<void> _editPlan(PlanSummary summary) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PlanEditorPage(
          session: widget.session,
          initialPeriod: _period,
          planId: summary.plan.id,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (changed == true && mounted) {
      setState(() {});
      widget.onChanged?.call();
    }
  }

  Future<void> _showPlanActions(PlanSummary summary) async {
    await showLedgerModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  summary.plan.spec.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                subtitle: Text(_phaseLabel(summary.phase)),
              ),
              if (!summary.plan.closed)
                ListTile(
                  key: const ValueKey('plan-action-edit'),
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('编辑计划'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _editPlan(summary);
                  },
                ),
              if (!summary.plan.closed && !summary.plan.paused)
                ListTile(
                  key: const ValueKey('plan-action-pause'),
                  leading: const Icon(Icons.pause_circle_outline),
                  title: const Text('暂停计划'),
                  subtitle: const Text('暂停后不再要求留存，也不从预算让出'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _setPaused(summary, paused: true);
                  },
                ),
              if (!summary.plan.closed && summary.plan.paused)
                ListTile(
                  key: const ValueKey('plan-action-resume'),
                  leading: const Icon(Icons.play_circle_outline),
                  title: const Text('启动计划'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _setPaused(summary, paused: false);
                  },
                ),
              if (!summary.plan.closed)
                ListTile(
                  key: const ValueKey('plan-action-close'),
                  leading: const Icon(Icons.flag_outlined),
                  title: const Text('结束计划'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _closePlan(summary);
                  },
                ),
              ListTile(
                key: const ValueKey('plan-action-delete'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('删除计划'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _deletePlan(summary);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _closePlan(PlanSummary summary) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('结束这个计划？'),
        confirmLabel: '结束',
        confirmKey: const ValueKey('plan-close-confirm'),
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('结束后不再为它留存，也不再从日常预算让出。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await PlanLifecycleUseCase(
        session: widget.session,
      ).close(summary.plan.id);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _expandedPlanId = null);
    widget.onChanged?.call();
  }

  Future<void> _setPaused(PlanSummary summary, {required bool paused}) async {
    try {
      final lifecycle = PlanLifecycleUseCase(session: widget.session);
      if (paused) {
        await lifecycle.pause(summary.plan.id);
      } else {
        await lifecycle.resume(summary.plan.id);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _deletePlan(PlanSummary summary) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这个计划？'),
        confirmLabel: '删除',
        confirmKey: const ValueKey('plan-delete-confirm'),
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('删除后这个计划不会再出现在列表里；真实流水、账户余额和已经结算的记录都保留。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await PlanLifecycleUseCase(
        session: widget.session,
      ).delete(summary.plan.id);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('删除失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _expandedPlanId = null);
    widget.onChanged?.call();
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
    // 现金池余额只能从今天向后推演，但最低值和可行性只统计所选区间。
    final forecastDays = period.end.difference(today).inDays;
    final rolling = period.end.isAfter(today)
        ? widget.session.rollingForecast(days: forecastDays, from: period.start)
        : null;
    final net = forecast.expectedIncomeCents - forecast.expectedExpenseCents;
    final recurringRules =
        widget.session.planRecurrences.current.values
            .where(
              (rule) =>
                  rule.defaults.usage == PlanUsage.activity &&
                  !widget.session.planRecurrences.stoppedOn.containsKey(
                    rule.id,
                  ),
            )
            .toList(growable: false)
          ..sort((a, b) => a.title.compareTo(b.title));
    final pendingConfirm = widget.session.planning.flows
        .where((flow) => flow.state == FutureFlowState.overdue)
        .length;
    final planItems = [
      for (final item in widget.session.unifiedPlans)
        if (item case SpecialPlanItem(:final summary)) summary,
    ];
    final visiblePlans = planItems.where((summary) {
      return switch (_planFilter) {
        _PlanTypeFilter.all => summary.phase != PlanPhase.closed,
        _PlanTypeFilter.saving =>
          !summary.plan.closed &&
              summary.plan.spec.targetDirection == PlanTargetDirection.inflow,
        _PlanTypeFilter.spending =>
          !summary.plan.closed &&
              summary.plan.spec.targetDirection != PlanTargetDirection.inflow,
        _PlanTypeFilter.closed => summary.phase == PlanPhase.closed,
      };
    }).toList();

    return CustomScrollView(
      slivers: [
        if (widget.showInlineRangeSelector)
          SliverPersistentHeader(
            pinned: true,
            delegate: _PlanningRangeHeaderDelegate(
              topInset: widget.contentTopInset,
              selector: PlanningRangeSelector(
                selected: _range,
                period: period,
                now: widget.session.now,
                onSelected: _selectRange,
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            20,
            widget.showInlineRangeSelector ? 4 : 8 + widget.contentTopInset,
            20,
            168,
          ),
          sliver: SliverList.list(
            children: [
              if (budget.envelopes.isNotEmpty) ...[
                _BudgetCard(
                  budget: budget,
                  session: widget.session,
                  onEdit: _editBudget,
                ),
                const SizedBox(height: 20),
              ],
              _PlanningCard(
                forecast: forecast,
                net: net,
                pendingConfirm: pendingConfirm,
                rolling: rolling,
                incomeLinkedEnvelopes: [
                  for (final envelope in widget.session.budgetNow.envelopes)
                    if (envelope.incomeLinked &&
                        envelope.direction == PlanDirection.outflow &&
                        envelope.scope == BudgetScope.total)
                      envelope,
                ],
                calendar: PlanningCalendarCard(
                  period: period,
                  entries: planningCalendarEntriesForSession(
                    session: widget.session,
                    flows: widget.session.planning.flows,
                  ),
                  today: widget.session.now,
                  title: null,
                  showContainer: false,
                ),
              ),
              const SizedBox(height: 20),
              Text('计划', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (value, label) in const [
                      (_PlanTypeFilter.all, '全部'),
                      (_PlanTypeFilter.saving, '攒钱'),
                      (_PlanTypeFilter.spending, '支出'),
                      (_PlanTypeFilter.closed, '已结束'),
                    ]) ...[
                      ChoiceChip(
                        key: ValueKey('plan-filter-${value.name}'),
                        label: Text(label),
                        selected: _planFilter == value,
                        onSelected: (_) => setState(() => _planFilter = value),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _SpecialPlanSection(
                rolling: rolling,
                items: visiblePlans,
                expandedPlanId: _expandedPlanId,
                emptyMessage: switch (_planFilter) {
                  _PlanTypeFilter.all => '还没有进行中的计划。',
                  _PlanTypeFilter.saving => '没有攒钱计划。',
                  _PlanTypeFilter.spending => '没有支出计划。',
                  _PlanTypeFilter.closed => '没有已结束的计划。',
                },
                onToggle: (summary) => setState(
                  () => _expandedPlanId = _expandedPlanId == summary.plan.id
                      ? null
                      : summary.plan.id,
                ),
                onLongPress: _showPlanActions,
                onEdit: _editPlan,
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
              const SizedBox(height: 20),
              Text('周期事件', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              _RecurringEventSection(
                session: widget.session,
                rules: recurringRules,
                onEdit: (rule) async {
                  await Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => RecurringEventEditorPage(
                        session: widget.session,
                        initialPeriod: _period,
                        ruleId: rule.id,
                        onChanged: widget.onChanged,
                      ),
                    ),
                  );
                  if (mounted) {
                    setState(() {});
                    widget.onChanged?.call();
                  }
                },
              ),
            ],
          ),
        ),
      ],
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
    this.collapse = 1,
  });

  final PlanningRange selected;
  final ReportPeriod period;
  final DateTime now;
  final Future<void> Function(PlanningRange range, DateTimeRange? customRange)
  onSelected;
  final double collapse;

  String get _rangeLabel {
    final start = period.start;
    final end = period.end.subtract(const Duration(days: 1));
    final startText = '${start.month}月${start.day}日';
    final endText = '${end.month}月${end.day}日';
    if (start.year != end.year) {
      return '${start.year}年$startText – ${end.year}年$endText';
    }
    return '$startText – $endText';
  }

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
    final liquid = ledgerUsesLiquidGlass(context);
    final collapsed = collapse.clamp(0.0, 1.0);
    final largeSize = theme.textTheme.headlineSmall?.fontSize ?? 24;
    final smallSize = theme.textTheme.titleSmall?.fontSize ?? 14;
    final fontSize = largeSize - (largeSize - smallSize) * collapsed;
    const items = [
      (PlanningRange.week, '本周'),
      (PlanningRange.month, '本月'),
      (PlanningRange.year, '今年'),
      (PlanningRange.nextMonth, '次月'),
      (PlanningRange.custom, '自定义'),
    ];
    return LedgerPopupMenu<PlanningRange>(
      key: const ValueKey('planning-range-selector'),
      glassTrigger: true,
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
        constraints: const BoxConstraints(maxWidth: 330),
        child: Container(
          height: PageToolbar.itemExtentOf(context),
          padding: EdgeInsets.symmetric(horizontal: 12 * collapsed),
          decoration: BoxDecoration(
            // 液态玻璃由下拉触发器自己绘制；自定义容器只在常规档位
            // 保留实色底，避免静态时把玻璃盖住。
            color: liquid
                ? Colors.transparent
                : theme.colorScheme.surfaceContainerHigh.withValues(
                    alpha: collapsed,
                  ),
            borderRadius: context.ledgerShapes.circular(18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _rangeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontSize: fontSize,
                    height: 1.05,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              SizedBox(width: 6 * collapsed),
              Opacity(
                opacity: collapsed,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 21,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanningRangeHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _PlanningRangeHeaderDelegate({
    required this.topInset,
    required this.selector,
  });

  final double topInset;
  final PlanningRangeSelector selector;

  @override
  double get minExtent => topInset + 54;

  @override
  double get maxExtent => topInset + 84;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final progress = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(
          alpha: overlapsContent ? 1 : progress,
        ),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: progress),
          ),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, topInset, 20, 4),
        child: Align(
          alignment: Alignment.center,
          child: PlanningRangeSelector(
            selected: selector.selected,
            period: selector.period,
            now: selector.now,
            onSelected: selector.onSelected,
            collapse: progress,
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _PlanningRangeHeaderDelegate oldDelegate) =>
      oldDelegate.topInset != topInset || oldDelegate.selector != selector;
}

/// 自定义区间弹层：在一张月历里直接选择起点与终点。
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
  late DateTime _month = DateTime(_start.year, _start.month);
  bool _selectingEnd = false;

  static const _weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

  void _pick(DateTime value) {
    final date = DateTime(value.year, value.month, value.day);
    setState(() {
      if (!_selectingEnd) {
        _start = date;
        _end = date;
        _selectingEnd = true;
      } else {
        if (date.isBefore(_start)) {
          _end = _start;
          _start = date;
        } else {
          _end = date;
        }
        _selectingEnd = false;
      }
    });
  }

  void _shiftMonth(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    final first = DateTime(widget.firstDate.year, widget.firstDate.month);
    final last = DateTime(widget.lastDate.year, widget.lastDate.month);
    if (next.isBefore(first) || next.isAfter(last)) return;
    setState(() => _month = next);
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
              const SizedBox(height: 6),
              Text(
                _selectingEnd
                    ? '选择结束日'
                    : '${_dateText(_start)} → ${_dateText(_end)}',
                key: const ValueKey('planning-picker-range'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('planning-picker-prev'),
                    tooltip: '上个月',
                    onPressed: () => _shiftMonth(-1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(
                      '${_month.year}年 ${_month.month}月',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('planning-picker-next'),
                    tooltip: '下个月',
                    onPressed: () => _shiftMonth(1),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (final day in _weekdayNames)
                    Expanded(
                      child: Text(
                        day,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              _RangeCalendarGrid(
                month: _month,
                start: _start,
                end: _end,
                firstDate: widget.firstDate,
                lastDate: widget.lastDate,
                onSelected: _pick,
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
                      onPressed: !_selectingEnd && !_end.isBefore(_start)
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

/// 一张月历同时选择起止日。起点为实心，终点为空心，中间日期用浅色带
/// 连成区间，避免在两个日期选择器之间来回切换。
class _RangeCalendarGrid extends StatelessWidget {
  const _RangeCalendarGrid({
    required this.month,
    required this.start,
    required this.end,
    required this.firstDate,
    required this.lastDate,
    required this.onSelected,
  });

  final DateTime month;
  final DateTime start;
  final DateTime end;
  final DateTime firstDate;
  final DateTime lastDate;
  final ValueChanged<DateTime> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = DateTime(month.year, month.month);
    final next = DateTime(month.year, month.month + 1);
    final leading = first.weekday - 1;
    final total = leading + next.difference(first).inDays;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: (total / 7).ceil() * 7,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 7,
        childAspectRatio: 1.08,
      ),
      itemBuilder: (context, index) {
        final dayNumber = index - leading + 1;
        final count = next.difference(first).inDays;
        if (dayNumber < 1 || dayNumber > count) return const SizedBox.shrink();
        final date = DateTime(month.year, month.month, dayNumber);
        final enabled = !date.isBefore(firstDate) && !date.isAfter(lastDate);
        final isStart = date == start;
        final isEnd = date == end && end != start;
        final inRange = date.isAfter(start) && date.isBefore(end);
        return InkWell(
          key: ValueKey('planning-picker-day-$dayNumber'),
          borderRadius: context.ledgerShapes.circular(14),
          onTap: enabled ? () => onSelected(date) : null,
          child: Ink(
            key: isEnd ? const ValueKey('planning-picker-end') : null,
            decoration: BoxDecoration(
              color: inRange
                  ? theme.colorScheme.primaryContainer.withValues(alpha: 0.55)
                  : null,
              shape: BoxShape.circle,
              border: isEnd
                  ? Border.all(color: theme.colorScheme.primary, width: 1.6)
                  : null,
            ),
            child: Center(
              child: Container(
                key: isStart ? const ValueKey('planning-picker-start') : null,
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isStart ? theme.colorScheme.primary : null,
                ),
                child: Text(
                  '$dayNumber',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: !enabled
                        ? theme.colorScheme.onSurface.withValues(alpha: 0.28)
                        : isStart
                        ? theme.colorScheme.onPrimary
                        : isEnd
                        ? theme.colorScheme.primary
                        : null,
                    fontWeight: isStart || isEnd
                        ? FontWeight.w700
                        : FontWeight.w400,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    required this.budget,
    required this.session,
    required this.onEdit,
  });

  final BudgetView budget;
  final LedgerSession session;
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
      key: const ValueKey('planning-budget-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('预算', style: theme.textTheme.titleMedium)),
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
                    hasCompanion: session.planSemantics.all.any(
                      (policy) => policy.servesBudgetId == envelope.planId,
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

class _EnvelopeRow extends StatelessWidget {
  const _EnvelopeRow({
    required this.envelope,
    this.categoryName,
    this.hasCompanion = false,
  });

  final BudgetEnvelope envelope;
  final String? categoryName;
  final bool hasCompanion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final category = envelope.scope == BudgetScope.category
        ? categoryName ?? '类目预算'
        : '总计';
    final progress = envelope.spendableCents <= 0
        ? 0.0
        : (envelope.actualCents / envelope.spendableCents).clamp(0.0, 1.0);
    final available = envelope.spendableAvailableCents;
    final over = available < 0;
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
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '预算 ¥ ${Money(envelope.effectiveAllocatedCents)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    '可用 ¥ ${Money(available)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: over
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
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
          if (envelope.reservedForPlansCents > 0 ||
              envelope.dailyAvailableCents != null ||
              hasCompanion) ...[
            const SizedBox(height: 4),
            Text(
              [
                if (envelope.reservedForPlansCents > 0)
                  '为计划安排 ¥ ${Money(envelope.reservedForPlansCents)}',
                if (envelope.dailyAvailableCents != null)
                  '今日可用 ¥ ${Money(envelope.dailyAvailableCents!)}',
                if (hasCompanion) '有伴生攒钱计划',
              ].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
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
    required this.rolling,
    required this.incomeLinkedEnvelopes,
    required this.calendar,
  });

  final ForecastView forecast;
  final int net;
  final int pendingConfirm;
  final RollingForecastView? rolling;
  final List<BudgetEnvelope> incomeLinkedEnvelopes;
  final Widget calendar;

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
      key: const ValueKey('planning-summary-calendar-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: _NetMetric(
              cents: net,
              color: net >= 0
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.error,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
                const SizedBox(height: 10),
                Text(
                  '资金转移 ¥ ${Money(forecast.expectedTransferCents)} · '
                  '归还本金 ¥ ${Money(forecast.expectedRepaymentCents)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (forecast.unplacedIncomeCents != 0 ||
                    forecast.unplacedExpenseCents != 0)
                  Text(
                    '日期未定：收入 ¥ ${Money(forecast.unplacedIncomeCents)} / '
                    '支出 ¥ ${Money(forecast.unplacedExpenseCents)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                if (pendingConfirm > 0) ...[
                  const SizedBox(height: 4),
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
          if (rolling case final RollingForecastView rolling)
            _AllocationSummary(
              rolling: rolling,
              incomeLinkedEnvelopes: incomeLinkedEnvelopes,
            ),
          const Divider(height: 24),
          calendar,
        ],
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

class _SpecialPlanSection extends StatelessWidget {
  const _SpecialPlanSection({
    required this.rolling,
    required this.items,
    required this.expandedPlanId,
    required this.emptyMessage,
    required this.onToggle,
    required this.onLongPress,
    required this.onEdit,
    required this.onOpen,
  });

  final RollingForecastView? rolling;
  final List<PlanSummary> items;
  final String? expandedPlanId;
  final String emptyMessage;
  final ValueChanged<PlanSummary> onToggle;
  final ValueChanged<PlanSummary> onLongPress;
  final ValueChanged<PlanSummary> onEdit;
  final ValueChanged<PlanSummary> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (items.isEmpty) {
      return LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            emptyMessage,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, summary) in items.indexed) ...[
          if (index > 0) const SizedBox(height: 12),
          _PlanCard(
            summary: summary,
            conclusion: rolling?.conclusionOf(summary.plan.id),
            expanded: expandedPlanId == summary.plan.id,
            onTap: () => onToggle(summary),
            onLongPress: () => onLongPress(summary),
            onEdit: () => onEdit(summary),
            onOpen: () => onOpen(summary),
          ),
        ],
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.summary,
    required this.onTap,
    required this.onLongPress,
    required this.onEdit,
    required this.onOpen,
    required this.expanded,
    this.conclusion,
  });

  final PlanSummary summary;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onEdit;
  final VoidCallback onOpen;
  final bool expanded;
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
        '外部 ¥ ${Money(funding.externalCents)} · 建议月留 ¥ ${Money(funding.monthlyContributionCents)}（未自动安排）'
      else if (funding != null)
        '外部已覆盖',
    ];
    return LedgerGlassCard(
      key: ValueKey('plan-card:${summary.plan.id}'),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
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
              if (expanded) ...[
                const Divider(height: 24),
                Text(
                  '计划详情',
                  key: ValueKey('plan-expanded:${summary.plan.id}'),
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  '范围：${summary.effectiveStartAt == null ? '长期' : _dateText(summary.effectiveStartAt!)}'
                  '${summary.effectiveEndAt == null ? '' : ' 至 ${_dateText(summary.effectiveEndAt!)}'}',
                ),
                Text('未结成员：${summary.openMemberCount} 笔'),
                if (funding != null) Text('已留存 ¥ ${Money(funding.savedCents)}'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (!summary.plan.closed)
                      TextButton.icon(
                        key: ValueKey('plan-edit:${summary.plan.id}'),
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('编辑'),
                      ),
                    TextButton(
                      key: ValueKey('plan-members:${summary.plan.id}'),
                      onPressed: onOpen,
                      child: const Text('成员与资金'),
                    ),
                  ],
                ),
              ],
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
  PlanFeasibility.conflict => '和其他计划抢钱',
  PlanFeasibility.baselineShortfall => '已承诺基线已见底',
  PlanFeasibility.feasible => '可行',
};

String _phaseLabel(PlanPhase phase) => switch (phase) {
  PlanPhase.upcoming => '即将开始',
  PlanPhase.active => '进行中',
  PlanPhase.expired => '已过期',
  PlanPhase.closed => '已结束',
  PlanPhase.paused => '已暂停',
};

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

/// 规划卡里的资金余量摘要。区间入口由页面头部统一提供，这里不重复写日期。
class _AllocationSummary extends StatelessWidget {
  const _AllocationSummary({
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
              '计划月留合计 ¥ ${Money(rolling.planMonthlySavingCents)}',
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
    );
  }
}

class _RecurringEventSection extends StatelessWidget {
  const _RecurringEventSection({
    required this.session,
    required this.rules,
    required this.onEdit,
  });

  final LedgerSession session;
  final List<PlanRecurrenceRule> rules;
  final ValueChanged<PlanRecurrenceRule> onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (rules.isEmpty) {
      return LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '还没有周期事件。工资、房租、订阅等重复收支会在这里管理。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final today = DateTime(
      session.now.year,
      session.now.month,
      session.now.day,
    );
    return LedgerGlassCard(
      child: Column(
        children: [
          for (final (index, rule) in rules.indexed) ...[
            if (index > 0) const Divider(height: 1),
            ListTile(
              key: ValueKey('recurring-event-row:${rule.id}'),
              leading: CircleAvatar(
                child: Icon(
                  rule.defaults.savingPlan
                      ? Icons.savings_outlined
                      : rule.direction == PlanBudgetDirection.inflow
                      ? Icons.south_west
                      : Icons.north_east,
                  size: 18,
                ),
              ),
              title: Text(rule.title),
              subtitle: Text(
                '${rule.defaults.savingPlan
                    ? '存钱'
                    : rule.direction == PlanBudgetDirection.inflow
                    ? '收入'
                    : '支出'}'
                ' · ${_recurrenceLabel(rule)}'
                ' · 下次 ${_recurringDate(_nextRecurringDay(rule, today))}',
              ),
              trailing: Text(
                '¥ ${Money(rule.amountCents)}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color:
                      rule.defaults.savingPlan ||
                          rule.direction == PlanBudgetDirection.inflow
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              onTap: () => onEdit(rule),
            ),
          ],
        ],
      ),
    );
  }
}

String _recurrenceLabel(PlanRecurrenceRule rule) {
  final unit = switch (rule.unit) {
    PlanRecurrenceUnit.week => '周',
    PlanRecurrenceUnit.month => '月',
    PlanRecurrenceUnit.quarter => '季',
    PlanRecurrenceUnit.year => '年',
    PlanRecurrenceUnit.day => '日',
  };
  return rule.interval == 1 ? '每$unit' : '每 ${rule.interval} $unit';
}

DateTime _nextRecurringDay(PlanRecurrenceRule rule, DateTime today) {
  for (final slot in planRecurrenceSlots(
    rule,
    DateTime(today.year + 2, today.month, today.day),
  )) {
    if (!slot.period.start.isBefore(today)) return slot.period.start;
  }
  return rule.anchorDate;
}

String _recurringDate(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
