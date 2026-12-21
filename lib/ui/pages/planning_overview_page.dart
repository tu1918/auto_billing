import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/budget.dart';
import '../../application/usecases/plan_lifecycle.dart';
import '../../application/usecases/plan_migration.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../core/money.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/forecast_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/rolling_forecast_view.dart';
import '../../domain/rules/report.dart';
import '../adapters/budget_entry_plan_adapter.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/budget_entry_dialog.dart';
import '../widgets/glass_effect.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_form_dialog.dart';
import '../planning/planning_ledger.dart';
import '../widgets/planning_cashflow_calendar.dart';
import '../widgets/plan_archive_sheet.dart';
import '../widgets/planning_unified_list.dart';
import 'expense_plan_editor_page.dart';
import 'plan_create_sheet.dart';
import 'plan_detail_page.dart';
import 'plan_editor_page.dart';
import 'plan_node_detail_page.dart';
import 'planning_record_detail_page.dart';
import 'recurring_event_editor_page.dart';
import 'party_detail_page.dart';
import 'smart_repayment_occurrence_page.dart';
import 'smart_repayment_plans_page.dart';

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

enum _PlanningTagFilter { all, due, recurring, income, budget, transfer }

String _tagFilterLabel(_PlanningTagFilter filter) => switch (filter) {
  _PlanningTagFilter.all => '全部',
  _PlanningTagFilter.due => '待收待还',
  _PlanningTagFilter.recurring => '周期',
  _PlanningTagFilter.income => '收入计划',
  _PlanningTagFilter.budget => '支出预算',
  _PlanningTagFilter.transfer => '资金转移',
};

bool _tagFilterMatches(_PlanningTagFilter filter, PlanningEntry entry) =>
    switch (filter) {
      _PlanningTagFilter.all => true,
      _PlanningTagFilter.due => entry.tag == PlanningEntryTag.due,
      _PlanningTagFilter.recurring => entry.tag == PlanningEntryTag.recurring,
      _PlanningTagFilter.income => entry.tag == PlanningEntryTag.income,
      _PlanningTagFilter.budget => entry.tag == PlanningEntryTag.budget,
      _PlanningTagFilter.transfer => entry.tag == PlanningEntryTag.transfer,
    };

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
    this.collapseProgress,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final bool accountTrackingEnabled;
  final double contentTopInset;

  /// 首页顶栏持有区间时传入；为空时保留组件内的兜底状态。
  final PlanningRange? range;
  final DateTimeRange? customRange;
  final Future<void> Function(PlanningRange range, DateTimeRange? customRange)?
  onRangeChanged;

  /// 收起进度：0 是页面顶上的完整药丸，1 是已滚出顶栏。
  ///
  /// 顶层首页按滚动位置喂这个值；内容区这颗药丸跟着进度淡出。顶栏里的
  /// 日历按钮改为越过滚动阈值后与首页回顶键同一节奏展开。
  final ValueListenable<double>? collapseProgress;

  @override
  State<PlanningOverviewPage> createState() => PlanningOverviewPageState();
}

class PlanningOverviewPageState extends State<PlanningOverviewPage> {
  /// 没有外部状态（例如直接预览本页）时的兜底区间。
  PlanningRange _localRange = PlanningRange.week;
  DateTimeRange? _localCustomRange;
  _PlanningTagFilter _planFilter = _PlanningTagFilter.all;

  PlanningRange get _range => widget.range ?? _localRange;
  DateTimeRange? get _customRange => widget.customRange ?? _localCustomRange;

  @override
  void initState() {
    super.initState();
    unawaited(_ensureOccurrences());
  }

  @override
  void didUpdateWidget(covariant PlanningOverviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 顶栏换了区间后，把新区间里的期次先补齐再渲染。
    final oldPeriod = planningReportPeriod(
      now: widget.session.now,
      range: oldWidget.range ?? _localRange,
      customRange: oldWidget.customRange ?? _localCustomRange,
    );
    if (oldPeriod.end != _period.end) unawaited(_ensureOccurrences());
  }

  /// 页面顶上的时间范围药丸。
  ///
  /// 收起时药丸跟着滚动进度淡出：它滑到顶栏底下时化掉；
  /// 越过阈值后由顶栏那颗日历按钮按同一套 220ms 过渡接管。
  Widget _rangeSelector(ReportPeriod period) {
    final selector = PlanningRangeSelector(
      selected: _range,
      period: period,
      now: widget.session.now,
      onSelected: _selectRange,
    );
    final progress = widget.collapseProgress;
    if (progress == null) return selector;
    return ValueListenableBuilder<double>(
      key: const ValueKey('planning-range-collapse-fade'),
      valueListenable: progress,
      builder: (context, value, child) {
        // 药丸一滑到顶栏底下就开始化掉：越收越淡，最后交给顶栏那颗按钮。
        final fade = (value * value).clamp(0.0, 1.0);
        // 化透之后不再接点击：这段时间由顶栏那颗日历按钮接管。
        return IgnorePointer(
          ignoring: fade > 0.9,
          child: Opacity(opacity: 1 - fade, child: child),
        );
      },
      child: selector,
    );
  }

  Future<void> _selectRange(PlanningRange value, DateTimeRange? custom) async {
    final onRangeChanged = widget.onRangeChanged;
    if (onRangeChanged != null) {
      await onRangeChanged(value, custom);
      return;
    }
    setState(() {
      _localRange = value;
      _localCustomRange = custom;
    });
    unawaited(_ensureOccurrences());
  }

  /// 列表与日历只渲染期次节点、不渲染规则：看哪个区间，就先把该区间的期次补齐。
  Future<void> _ensureOccurrences() async {
    try {
      final created = await PlanRecurrenceUseCase(session: widget.session)
          .materializeAllThrough(_period.end);
      if (created > 0 && mounted) setState(() {});
    } on Object {
      // 物化失败不影响既有节点照常展示。
    }
  }

  ReportPeriod get _period => planningReportPeriod(
    now: widget.session.now,
    range: _range,
    customRange: _customRange,
  );

  Future<void> _editBudget(BudgetEnvelope envelope) async {
    if (isUnifiedBudgetNode(widget.session, envelope.planId)) {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => ExpensePlanEditorPage(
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

  /// 手动丢弃无法转换的旧计划：迁移不猜测，不符合条件的由用户决定丢掉。
  Future<void> _discardPending() async {
    final count = widget.session.planMigration.pending.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('丢弃无法转换的旧计划？'),
        content: Text('有 $count 条旧计划不符合转换条件，丢弃后不再显示，也无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('plan-migration-discard-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('丢弃'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final discarded = await PlanMigrationUseCase(session: widget.session)
          .discardPending();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已丢弃 $discarded 条旧计划')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('丢弃失败：$error')));
    }
  }

  /// 统一列表与日历里的计划共用同一个入口：按来源打开对应的编辑 / 详情页。
  Future<void> _openEntry(PlanningEntry entry) async {
    switch (entry.source) {
      case BudgetEntrySource(:final envelope):
        await _editBudget(envelope);
        return;
      case FlowEntrySource(:final flow):
        // 统一节点走节点详情；只剩还没丢弃的旧记录才走旧详情页。
        if (widget.session.planBudgetView.byId(flow.spec.id) != null) {
          await Navigator.of(context).push<bool>(
            MaterialPageRoute<bool>(
              builder: (_) => PlanNodeDetailPage(
                session: widget.session,
                nodeId: flow.spec.id,
                onChanged: widget.onChanged,
              ),
            ),
          );
          break;
        }
        await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => PlanningRecordDetailPage(
              session: widget.session,
              flowId: flow.spec.id,
              onChanged: widget.onChanged,
            ),
          ),
        );
      case GoalEntrySource(:final summary):
        await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => PlanDetailPage(
              session: widget.session,
              planId: summary.plan.id,
              onChanged: widget.onChanged,
              accountTrackingEnabled: widget.accountTrackingEnabled,
            ),
          ),
        );
      case SmartRepaymentEntrySource(:final occurrence):
        // 日历色带点进来直接看这一期：消费来源、还款流水与改期。
        await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => SmartRepaymentOccurrencePage(
              session: widget.session,
              occurrenceId: occurrence.id,
              onChanged: widget.onChanged,
            ),
          ),
        );
      case PartyDebtEntrySource(:final position):
        await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => PartyDetailPage(
              session: widget.session,
              partyName: position.name,
              onChanged: widget.onChanged,
            ),
          ),
        );
      case RecurrenceRuleEntrySource(:final rule):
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
    }
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  /// 供首页底部托盘的「创建计划」按钮调用。
  Future<void> openPlanEditor() => _openPlanEditor();

  Future<void> openSmartRepaymentPlans() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SmartRepaymentPlansPage(
          session: widget.session,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _openPlanEditor() async {
    final kind = await showPlanCreateSheet(context);
    if (kind == null || !mounted) return;
    switch (kind) {
      case PlanCreateKind.expensePlan:
        final created = await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => ExpensePlanEditorPage(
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
            content: Text(
              widget.accountTrackingEnabled
                  ? '计划已保存。下一步可以安排资金，也可以暂时不安排。'
                  : '计划已保存。',
            ),
            action: widget.accountTrackingEnabled
                ? SnackBarAction(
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
                  )
                : null,
          ),
        );
      }
    }
  }

  Future<void> _editPlan(PlanSummary summary) async {
    // 统一之后的支出目标走同一个支出计划编辑器；攒钱计划和还没迁移的旧计划
    // 仍走攒钱编辑器（旧计划的方向由它自己的分段切换决定）。
    final node = widget.session.planBudgetView.byId(summary.plan.id);
    final expenseGoal = node?.direction == PlanBudgetDirection.outflow;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => expenseGoal
            ? ExpensePlanEditorPage(
                session: widget.session,
                initialPeriod: _period,
                nodeId: summary.plan.id,
                onChanged: widget.onChanged,
              )
            : PlanEditorPage(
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
      await PlanLifecycleUseCase(session: widget.session)
          .close(summary.plan.id);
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$error')));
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
        child: const Text('删除后这个计划不会再出现在列表里；真实流水和已经结算的记录都保留。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await PlanLifecycleUseCase(session: widget.session)
          .delete(summary.plan.id);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('删除失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final period = _period;
    final forecast = widget.session.forecast(period.start, period.end);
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
    final pendingConfirm = widget.session.planning.flows
        .where((flow) => flow.state == FutureFlowState.overdue)
        .length;
    final pendingMigration = widget.session.planMigration.pending.toList();
    final ledger = buildPlanningLedger(session: widget.session, period: period);
    final visibleEntries = [
      for (final entry in ledger.activeEntries)
        if (_tagFilterMatches(_planFilter, entry)) entry,
    ];
    final counts = <PlanningEntryTag, int>{
      for (final tag in PlanningEntryTag.values)
        tag: ledger.activeEntries.where((entry) => entry.tag == tag).length,
    };
    final overspentBudgets = [
      for (final entry in ledger.activeEntries)
        if (entry.source case BudgetEntrySource(:final envelope))
          if (envelope.availableCents < 0) entry,
    ];
    final notices = <String, String>{};
    if (rolling != null) {
      for (final entry in ledger.entries) {
        if (entry.source case GoalEntrySource(:final summary)) {
          final conclusion = rolling.conclusionOf(summary.plan.id);
          if (conclusion != null &&
              conclusion.status != PlanFeasibility.feasible) {
            notices[entry.id] = _conclusionText(conclusion);
          }
        }
      }
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(20, 8 + widget.contentTopInset, 20, 168),
          sliver: SliverList.list(
            children: [
              // 时间范围放在页面最顶上；上滑收起后由首页顶栏的
              // 日历按钮接管。
              Center(child: _rangeSelector(period)),
              const SizedBox(height: 14),
              _PlanningCard(
                forecast: forecast,
                ledger: ledger,
                pendingConfirm: pendingConfirm,
                rolling: rolling,
              ),
              const SizedBox(height: 16),
              // 图单独一张卡片，和计划 / 流水的汇总卡分开。
              PlanningCashflowCalendar(
                ledger: ledger,
                month: DateTime(period.start.year, period.start.month),
                today: widget.session.now,
                onEntryTap: _openEntry,
                showContainer: true,
              ),
              const SizedBox(height: 22),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text(
                      '所有计划',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Text(
                    '${ledger.entries.length} 个',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                '待收待还、周期、收入计划和支出预算只是标签；'
                '它们都在上面的收支日历里，也都在这一张列表里管理。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (overspentBudgets.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  key: const ValueKey('budget-overspent-alert'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error
                        .withValues(alpha: 0.08),
                    borderRadius: context.ledgerShapes.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 17,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          overspentBudgets.length == 1
                              ? '有 1 条预算已超支'
                              : '有 ${overspentBudgets.length} 条预算已超支',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (pendingMigration.isNotEmpty) ...[
                const SizedBox(height: 10),
                LedgerGlassCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 17,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '有 ${pendingMigration.length} 条旧计划无法自动转换',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('plan-migration-discard'),
                          onPressed: _discardPending,
                          child: const Text('丢弃'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final filter in _PlanningTagFilter.values)
                      if (filter != _PlanningTagFilter.transfer ||
                          (counts[PlanningEntryTag.transfer] ?? 0) > 0) ...[
                        ChoiceChip(
                          key: ValueKey('plan-filter-${filter.name}'),
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_tagFilterLabel(filter)),
                              const SizedBox(width: 4),
                              Text(
                                '${switch (filter) {
                                  _PlanningTagFilter.all => ledger.activeEntries.length,
                                  _PlanningTagFilter.due => counts[PlanningEntryTag.due] ?? 0,
                                  _PlanningTagFilter.recurring => counts[PlanningEntryTag.recurring] ?? 0,
                                  _PlanningTagFilter.income => counts[PlanningEntryTag.income] ?? 0,
                                  _PlanningTagFilter.budget => counts[PlanningEntryTag.budget] ?? 0,
                                  _PlanningTagFilter.transfer => counts[PlanningEntryTag.transfer] ?? 0,
                                }}',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                          selected: _planFilter == filter,
                          onSelected: (_) =>
                              setState(() => _planFilter = filter),
                        ),
                        const SizedBox(width: 8),
                      ],
                    if (ledger.archivedEntries.isNotEmpty) ...[
                      ActionChip(
                        key: const ValueKey('plan-archive'),
                        avatar: const Icon(
                          Icons.inventory_2_outlined,
                          size: 16,
                        ),
                        label: Text('归档 ${ledger.archivedEntries.length}'),
                        onPressed: () => showPlanArchiveSheet(
                          context,
                          ledger: ledger,
                          onEntryTap: _openEntry,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              PlanningUnifiedPlanList(
                entries: visibleEntries,
                ledger: ledger,
                notices: notices,
                onEntryTap: _openEntry,
                onLongPress: (entry) {
                  if (entry.source case GoalEntrySource(:final summary)) {
                    _showPlanActions(summary);
                  }
                },
                emptyMessage: switch (_planFilter) {
                  _PlanningTagFilter.all => '还没有计划，点右上角的加号开始。',
                  _PlanningTagFilter.due => '没有待收待还的往来计划。',
                  _PlanningTagFilter.recurring => '还没有周期计划。',
                  _PlanningTagFilter.income => '没有收入计划。',
                  _PlanningTagFilter.budget => '没有支出预算。',
                  _PlanningTagFilter.transfer => '没有资金转移计划。',
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 规划页顶部的金额总览。
///
/// 两个角度分开摆：计划看还没做完的事（完成 / 逾期 / 总数与未完成的钱），
/// 流水看已经发生的事（总收入 / 总支出）。两侧都不再给净收支，
/// 避免同一个数字换个说法再出现一次。
class _PlanningCard extends StatelessWidget {
  const _PlanningCard({
    required this.forecast,
    required this.ledger,
    required this.pendingConfirm,
    required this.rolling,
  });

  final ForecastView forecast;
  final PlanningLedger ledger;
  final int pendingConfirm;
  final RollingForecastView? rolling;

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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionTitle(
                  key: ValueKey('planning-summary-plan-title'),
                  label: '计划',
                  icon: Icons.event_note_outlined,
                ),
                const SizedBox(height: 10),
                _PlanCounts(
                  key: const ValueKey('planning-plan-counts'),
                  completed: ledger.planCompletedCount,
                  overdue: ledger.planOverdueCount,
                  total: ledger.planTotalCount,
                  budgetCount: ledger.budgetCount,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    cell(
                      '未完成支出',
                      forecast.expectedExpenseCents,
                      theme.colorScheme.error,
                    ),
                    const SizedBox(width: 12),
                    cell(
                      '未完成收入',
                      forecast.expectedIncomeCents,
                      theme.colorScheme.primary,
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
                // 「逾期」条数已经说过一遍；只有期次比计划条数还多时
                // （同一个计划有多笔没确认）才补这句，避免同一个数字出现两次。
                if (pendingConfirm > ledger.planOverdueCount) ...[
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
            _AllocationSummary(rolling: rolling),
          const Divider(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionTitle(
                  key: ValueKey('planning-summary-flow-title'),
                  label: '流水',
                  icon: Icons.receipt_long_outlined,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    cell(
                      '总收入',
                      ledger.actualIncomeCents,
                      theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    cell(
                      '总支出',
                      ledger.actualExpenseCents,
                      theme.colorScheme.error,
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
}

/// 总览里的小标题：计划 / 流水。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle({super.key, required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 15, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 计划条数：已完成 / 逾期 / 总数。逾期有值时才用醒目色。
class _PlanCounts extends StatelessWidget {
  const _PlanCounts({
    super.key,
    required this.completed,
    required this.overdue,
    required this.total,
    required this.budgetCount,
  });

  final int completed;
  final int overdue;
  final int total;

  /// 预算个数。预算只占额度，不参与完成与逾期的计数。
  final int budgetCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget one(String label, int count, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '$count',
          style: theme.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    return Row(
      children: [
        // 这三个数只数有到期日的事；预算是额度，单列出来，不混进来。
        Flexible(
          child: Text(
            '期次与目标',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 10),
        one('已完成', completed, theme.colorScheme.onSurface),
        const SizedBox(width: 14),
        one(
          '逾期',
          overdue,
          overdue > 0
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 14),
        one('共', total, theme.colorScheme.onSurface),
        if (budgetCount > 0) ...[
          const SizedBox(width: 14),
          Text(
            '预算 $budgetCount 个',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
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

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _phaseLabel(PlanPhase phase) => switch (phase) {
  PlanPhase.upcoming => '即将开始',
  PlanPhase.active => '进行中',
  PlanPhase.expired => '已过期',
  PlanPhase.closed => '已结束',
  PlanPhase.paused => '已暂停',
};

class _AllocationSummary extends StatelessWidget {
  const _AllocationSummary({required this.rolling});

  final RollingForecastView rolling;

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
        ],
      ),
    );
  }
}

/// 打开自定义区间弹层：在一张月历里直接选择起点与终点。
Future<DateTimeRange?> showPlanningRangePicker(
  BuildContext context, {
  required DateTime initialStart,
  required DateTime initialEnd,
  required DateTime firstDate,
  required DateTime lastDate,
}) async {
  // 对话框走根 Navigator Overlay，不会继承页面里的材质 Scope；
  // 显式把当前档位与强度带进弹层，日期网格才能保持液态玻璃。
  final glassMode = GlassEffectScope.notifierOf(context);
  final glassStrength = LiquidGlassStrengthScope.notifierOf(context);
  return showLedgerDialog<DateTimeRange>(
    context: context,
    builder: (_) {
      Widget dialog = _PlanningRangePickerDialog(
        initialStart: initialStart,
        initialEnd: initialEnd,
        firstDate: firstDate,
        lastDate: lastDate,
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
}

/// 选择规划页的时间范围：普通档位直接回调，自定义档位弹日历。
///
/// 页面顶上的药丸与顶栏药丸里的面板都走这一条流程，两处状态天然一致。
Future<void> choosePlanningRange(
  BuildContext context, {
  required PlanningRange value,
  required PlanningRange selected,
  required ReportPeriod period,
  required DateTime now,
  required Future<void> Function(
    PlanningRange range,
    DateTimeRange? customRange,
  )
  onSelected,
}) async {
  if (value != PlanningRange.custom) {
    await onSelected(value, null);
    return;
  }
  final today = DateTime(now.year, now.month, now.day);
  final first = selected == PlanningRange.custom ? period.start : today;
  final last = selected == PlanningRange.custom
      ? period.end.subtract(const Duration(days: 1))
      : today.add(const Duration(days: 29));
  final picked = await showPlanningRangePicker(
    context,
    initialStart: first,
    initialEnd: last,
    firstDate: DateTime(now.year - 5),
    lastDate: DateTime(now.year + 10, 12, 31),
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

/// 顶栏药丸里弹出的时间范围面板。
///
/// 与页面顶上的 [PlanningRangeSelector] 共用同一份状态：面板里换档位，
/// 页面顶上的药丸立刻跟着变。
final class PlanningRangePanel extends StatelessWidget {
  const PlanningRangePanel({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.onCustom,
  });

  final PlanningRange selected;
  final ValueChanged<PlanningRange> onSelected;
  final VoidCallback onCustom;

  static const _labels = <PlanningRange, String>{
    PlanningRange.week: '本周',
    PlanningRange.month: '本月',
    PlanningRange.year: '今年',
    PlanningRange.nextMonth: '次月',
    PlanningRange.custom: '自定义',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
        child: Column(
          key: const ValueKey('planning-range-panel'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('时间范围', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final range in PlanningRange.values) _row(context, range),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, PlanningRange range) {
    final theme = Theme.of(context);
    return InkWell(
      key: ValueKey('planning-range-${range.name}'),
      onTap: range == PlanningRange.custom ? onCustom : () => onSelected(range),
      borderRadius: context.ledgerShapes.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(_labels[range]!, style: theme.textTheme.bodyMedium),
            ),
            if (range == selected)
              Icon(
                Icons.check_rounded,
                size: 18,
                color: theme.colorScheme.primary,
              ),
          ],
        ),
      ),
    );
  }
}

/// 规划页的时间范围选择。
///
/// 页面顶上用完整形态；页面上滑收起后由首页顶栏药丸里的日历按钮接管。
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
    await choosePlanningRange(
      dialogContext,
      value: value,
      selected: selected,
      period: period,
      now: now,
      onSelected: onSelected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final liquid = ledgerUsesLiquidGlass(context);
    const items = [
      (PlanningRange.week, '本周'),
      (PlanningRange.month, '本月'),
      (PlanningRange.year, '今年'),
      (PlanningRange.nextMonth, '次月'),
      (PlanningRange.custom, '自定义'),
    ];
    return LedgerPopupMenu<PlanningRange>(
      key: const ValueKey('planning-range-selector'),
      tooltip: '切换时间范围',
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
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            // 液态玻璃由下拉触发器自己绘制；自定义容器只在常规档位
            // 保留实色底，避免静态时把玻璃盖住。
            color: liquid
                ? Colors.transparent
                : theme.colorScheme.surfaceContainerHigh,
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
                    height: 1.05,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 21,
                color: theme.colorScheme.onSurface,
              ),
            ],
          ),
        ),
      ),
    );
  }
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
