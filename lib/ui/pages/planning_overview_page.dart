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
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/spending_plan_view.dart';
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
import '../planning/allocation_groups.dart';
import '../planning/planning_ledger.dart';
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
import 'spending_plan_calculator_page.dart';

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
  String? _scopePlanId;
  final List<SpendingPlanDraft> _drafts = [];
  final Map<String, int> _amountOverrides = {};
  int _draftSeq = 0;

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

  List<Plan> get _scopePlans => [
    for (final plan in widget.session.planning.plans)
      if (!plan.closed &&
          plan.spec.targetCents != null &&
          plan.spec.targetDirection == PlanTargetDirection.outflow)
        plan,
  ];

  String? get _scopeId {
    final id = _scopePlanId;
    if (id == null) return null;
    return _scopePlans.any((plan) => plan.id == id) ? id : null;
  }

  /// 右上角「更多操作」里的支出规划计算器。
  Future<void> openSpendingCalculator() async {
    final period = _period;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SpendingPlanCalculatorPage(
          session: widget.session,
          initialPlanId: _scopeId,
          rangeStart: period.start,
          rangeEnd: period.end,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  /// 选择规划对象：全部资金、某个支出型计划，或新建支出计划。
  Future<void> _pickScope() async {
    final theme = Theme.of(context);
    final choice = await showLedgerModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('规划对象', style: theme.textTheme.titleMedium),
            ),
            ListTile(
              key: const ValueKey('planning-scope-all'),
              selected: _scopeId == null,
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: const Text('全部资金'),
              subtitle: const Text('按账户自由现金池推演后面的收支'),
              onTap: () => Navigator.of(sheetContext).pop(''),
            ),
            for (final plan in _scopePlans)
              ListTile(
                key: ValueKey('planning-scope-${plan.id}'),
                selected: _scopeId == plan.id,
                leading: const Icon(Icons.flag_outlined),
                title: Text(plan.spec.title),
                subtitle: Text('计划额度 ¥ ${Money(plan.spec.targetCents ?? 0)}'),
                onTap: () => Navigator.of(sheetContext).pop(plan.id),
              ),
            ListTile(
              key: const ValueKey('planning-scope-new'),
              leading: const Icon(Icons.add_rounded),
              title: const Text('新建支出计划…'),
              subtitle: const Text('给这笔支出设个额度，就能按它的额度来规划'),
              onTap: () => Navigator.of(sheetContext).pop(_newPlanScopeValue),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == _newPlanScopeValue) {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => ExpensePlanEditorPage(
            session: widget.session,
            initialPeriod: _period,
            onChanged: widget.onChanged,
          ),
        ),
      );
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
      return;
    }
    setState(() => _scopePlanId = choice.isEmpty ? null : choice);
  }

  Future<void> _editDraft(SpendingPlanDraft? existing) async {
    final result = await showLedgerDialog<SpendingPlanDraft>(
      context: context,
      builder: (_) => _DraftEditorDialog(
        today: widget.session.now,
        initialTitle: existing?.title,
        initialCents: existing?.cents,
        initialDay: existing?.day,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      final index = existing == null
          ? -1
          : _drafts.indexWhere((draft) => draft.id == existing.id);
      final draft = SpendingPlanDraft(
        id: existing?.id ?? 'd${_draftSeq++}',
        title: result.title,
        cents: result.cents,
        day: result.day,
      );
      if (index >= 0) {
        _drafts[index] = draft;
      } else {
        _drafts.add(draft);
      }
    });
  }

  void _removeDraft(SpendingPlanDraft draft) {
    setState(() => _drafts.removeWhere((item) => item.id == draft.id));
  }

  Future<void> _adjustInstance(SpendingPlanInstance instance) async {
    final decision = await showLedgerDialog<_AmountDecision>(
      context: context,
      builder: (_) => _AmountOverrideDialog(
        title: instance.title,
        initialCents: instance.cents.abs(),
        isInflow: instance.isInflow,
        canReset: instance.isOverridden,
      ),
    );
    if (decision == null || !mounted) return;
    setState(() {
      final cents = decision.cents;
      if (cents == null) {
        _amountOverrides.remove(instance.id);
      } else {
        _amountOverrides[instance.id] = cents;
      }
    });
  }

  void _resetInstance(SpendingPlanInstance instance) {
    setState(() => _amountOverrides.remove(instance.id));
  }

  /// 创建支出分期计划：按月均摊，期数固定，到期自动结束。
  Future<void> _createInstallment({
    required String title,
    required int totalCents,
    required DateTime firstDay,
  }) async {
    final today = widget.session.now;
    final todayDay = DateTime(today.year, today.month, today.day);
    final input = await showLedgerDialog<_InstallmentInput>(
      context: context,
      builder: (_) => _InstallmentDialog(
        title: title,
        totalCents: totalCents,
        firstDay: firstDay.isBefore(todayDay) ? todayDay : firstDay,
      ),
    );
    if (input == null || !mounted) return;
    final perCents = (input.totalCents / input.count).ceil();
    try {
      final recurrence = PlanRecurrenceUseCase(session: widget.session);
      final ruleId = await recurrence.create(
        CreatePlanRecurrence(
          title: input.title,
          direction: PlanBudgetDirection.outflow,
          amountCents: perCents,
          unit: PlanRecurrenceUnit.month,
          interval: 1,
          anchorDate: input.firstDay,
          maxOccurrences: input.count,
          placement: PlanRecurrencePlacement.onStartDay,
          defaults: const PlanRecurrenceDefaults(
            commitment: CommitmentKind.committed,
            usage: PlanUsage.detail,
            timingCertainty: TimingCertainty.fixed,
          ),
        ),
      );
      await recurrence.materialize(
        MaterializePlanRecurrence(
          ruleId: ruleId,
          throughDay: DateTime(today.year + 1, today.month, today.day),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('创建分期失败：$error')));
      return;
    }
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已创建支出分期：${input.title}，共 ${input.count} 期，'
          '每期 ¥ ${Money(perCents)}',
        ),
      ),
    );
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
    final theme = Theme.of(context);
    final period = _period;
    final view = widget.session.spendingPlan(
      planId: _scopeId,
      rangeStart: period.start,
      rangeEnd: period.end,
      drafts: _drafts,
      amountOverrides: _amountOverrides,
    );
    final pendingMigration = widget.session.planMigration.pending.toList();
    final instances = [
      for (final instance in view.instances)
        if (!instance.isDraft) instance,
    ];
    final groups = AllocationGroups.fromInstances(view.instances);

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(20, 8 + widget.contentTopInset, 20, 168),
          sliver: SliverList.list(
            children: [
              Center(child: _rangeSelector(period)),
              const SizedBox(height: 12),
              _SpendableCard(view: view, onPickScope: _pickScope),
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
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '有 ${pendingMigration.length} 条旧计划无法自动转换',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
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
              const SizedBox(height: 16),
              _LensCard(
                cardKey: const ValueKey('planning-income-card'),
                title: '收入预期',
                subtitle: '本区间确定能来的钱；待回笼只在到账月进现金流入，不算本月收入。',
                rows: [
                  _LensRow(
                    key: const ValueKey('planning-income-expected'),
                    label: '预期收入',
                    count: groups.expectedIncomes.length,
                    cents: groups.expectedIncomeCents,
                  ),
                  _LensRow(
                    key: const ValueKey('planning-income-receivable'),
                    label: '待回笼（不计入本月）',
                    count: groups.receivables.length,
                    cents: groups.receivableCents,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _LensCard(
                cardKey: const ValueKey('planning-allocation-card'),
                title: '分配计划',
                subtitle: '本区间攒钱留存、债务应还与开支预算的占用；想做的支出草稿不计入。',
                rows: [
                  _LensRow(
                    key: const ValueKey('planning-allocation-saving'),
                    label: '攒钱留存',
                    count: groups.savings.length,
                    cents: groups.savingCents,
                  ),
                  _LensRow(
                    key: const ValueKey('planning-allocation-debt'),
                    label: '债务应还',
                    count: groups.debts.length,
                    cents: groups.debtCents,
                  ),
                  _LensRow(
                    key: const ValueKey('planning-allocation-budget'),
                    label: '开支预算',
                    count: groups.budgets.length,
                    cents: groups.budgetCents,
                  ),
                ],
                totalLabel: '分配合计',
                totalCents: groups.allocationCents,
                totalKey: const ValueKey('planning-allocation-total'),
              ),
              const SizedBox(height: 22),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text('想做的支出', style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    '${_drafts.length} 笔',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('planning-draft-add'),
                    onPressed: () => _editDraft(null),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加'),
                  ),
                ],
              ),
              Text(
                '把想进行的支出写进去，实时算进可支配余额；只做试算，不写账本。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              if (_drafts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    '还没有写进想做的支出。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final draft in _drafts) ...[
                  _DraftRow(
                    draft: draft,
                    onEdit: () => _editDraft(draft),
                    onDelete: () => _removeDraft(draft),
                    onInstallment: () => _createInstallment(
                      title: draft.title,
                      totalCents: draft.cents,
                      firstDay: draft.day,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text('计划实例', style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    '${instances.length} 条',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '参与预算计算的收支、预算与留存；点金额可临时改（不保存），支出还能直接分期。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              if (instances.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '这个时间段内还没有参与预算计算的计划实例。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final instance in instances) ...[
                  _InstanceRow(
                    instance: instance,
                    onAdjust: () => _adjustInstance(instance),
                    onReset: () => _resetInstance(instance),
                    onInstallment:
                        instance.kind == SpendingNodeItemKind.expense &&
                            !instance.isBudget
                        ? () => _createInstallment(
                            title: instance.title,
                            totalCents: instance.cents.abs(),
                            firstDay: instance.day,
                          )
                        : null,
                  ),
                  const SizedBox(height: 8),
                ],
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('planning-details-entry'),
                  onPressed: () => _openDetails(period),
                  icon: const Icon(Icons.list_alt_outlined, size: 18),
                  label: const Text('全部计划明细'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openDetails(ReportPeriod period) async {
    final ledger = buildPlanningLedger(session: widget.session, period: period);
    final overspent = [
      for (final entry in ledger.activeEntries)
        if (entry.source case BudgetEntrySource(:final envelope))
          if (envelope.availableCents < 0) entry,
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.82,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '全部计划明细',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (ledger.archivedEntries.isNotEmpty)
                  ActionChip(
                    key: const ValueKey('plan-archive'),
                    avatar: const Icon(Icons.inventory_2_outlined, size: 16),
                    label: Text('归档 ${ledger.archivedEntries.length}'),
                    onPressed: () => showPlanArchiveSheet(
                      context,
                      ledger: ledger,
                      onEntryTap: _openEntry,
                    ),
                  ),
              ],
            ),
            if (overspent.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('budget-overspent-alert'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.error.withValues(
                    alpha: 0.08,
                  ),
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
                        overspent.length == 1
                            ? '有 1 条预算已超支'
                            : '有 ${overspent.length} 条预算已超支',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            PlanningUnifiedPlanList(
              entries: ledger.activeEntries,
              ledger: ledger,
              notices: const {},
              onEntryTap: (entry) async {
                Navigator.of(sheetContext).pop();
                await _openEntry(entry);
              },
              onLongPress: (entry) {
                if (entry.source case GoalEntrySource(:final summary)) {
                  Navigator.of(sheetContext).pop();
                  _showPlanActions(summary);
                }
              },
              emptyMessage: '还没有计划，点右上角的加号开始。',
            ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }
}

/// 可支配卡片：最多可支出 / 缺口、最早见红日、构成与占用警告。
class _SpendableCard extends StatelessWidget {
  const _SpendableCard({required this.view, required this.onPickScope});

  final SpendingPlanView view;
  final VoidCallback onPickScope;

  static String _percent(double? ratio) =>
      ratio == null ? '—' : '${(ratio * 100).toStringAsFixed(0)}%';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget metric(String label, String value, {Color? color}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: muted),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    String money(int cents) => '¥ ${Money(cents)}';

    final maxSpendable = view.maxSpendableCents ?? 0;
    final shortfall = view.anchorAvailable && maxSpendable < 0;
    final debtRatio = view.debtToIncomeRatio;
    final outflowRatio = view.outflowToIncomeRatio;

    return LedgerGlassCard(
      key: const ValueKey('planning-spendable-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${view.anchorTitle} · 可支配金额', style: muted),
                ),
                TextButton(
                  key: const ValueKey('planning-scope-selector'),
                  onPressed: onPickScope,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('规划对象'),
                      Icon(Icons.expand_more_rounded, size: 18),
                    ],
                  ),
                ),
              ],
            ),
            if (!view.anchorAvailable) ...[
              Text(
                '暂时算不出可支配金额',
                key: const ValueKey('planning-max-spendable'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                view.unavailableReason ?? '',
                key: const ValueKey('planning-unavailable-reason'),
                style: muted,
              ),
            ] else ...[
              Text('最多可支出', style: muted),
              const SizedBox(height: 2),
              Text(
                money(shortfall ? -maxSpendable : maxSpendable),
                key: const ValueKey('planning-max-spendable'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: shortfall ? error : null,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                shortfall
                    ? '按现在的安排，最早见红日会有这么多缺口。'
                    : '在保证后面的必付、预算下限和攒钱留存都不见红的前提下，还能自由支出这么多。',
                style: muted,
              ),
              if (view.shortfallAt case final at?) ...[
                const SizedBox(height: 4),
                Text(
                  '最早见红：${_dateText(at)}',
                  key: const ValueKey('planning-shortfall-at'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                metric(
                  '收入负债比',
                  _percent(debtRatio),
                  color: debtRatio != null && debtRatio >= 0.5 ? error : null,
                ),
                const SizedBox(width: 10),
                metric(
                  '刚性支出 / 收入',
                  _percent(outflowRatio),
                  color: outflowRatio != null && outflowRatio > 1
                      ? error
                      : null,
                ),
                const SizedBox(width: 10),
                metric('结余', money(view.surplusCents)),
              ],
            ),
            if (outflowRatio != null && outflowRatio > 1) ...[
              const SizedBox(height: 6),
              Text(
                '刚性支出已经超过预计收入，先补收入计划或压缩支出。',
                key: const ValueKey('planning-risk-warning'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (debtRatio != null && debtRatio >= 0.5) ...[
              const SizedBox(height: 6),
              Text(
                '还款已经占到收入的一半以上，新增大额支出前先留出还款空间。',
                key: const ValueKey('planning-risk-warning'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                metric('可支配起点', money(view.poolCents ?? 0)),
                const SizedBox(width: 10),
                metric(
                  '预期收入',
                  money(view.expectedIncomeCents),
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                metric('待回笼', money(view.receivableCents)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                metric('硬性流出', money(view.hardOutflowCents), color: error),
                const SizedBox(width: 10),
                metric('分配合计', money(view.allocationCents)),
                const SizedBox(width: 10),
                metric(
                  '预计流入',
                  money(view.inflowCents),
                  color: theme.colorScheme.primary,
                ),
              ],
            ),
            if (view.budgetOverflowCents > 0) ...[
              const SizedBox(height: 10),
              Text(
                '预算按上限花会占用其他预算 ¥ ${Money(view.budgetOverflowCents)}',
                key: const ValueKey('planning-overflow'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (view.incomeMissing) ...[
              const SizedBox(height: 6),
              Text(
                '未录入收入计划，结论仅供参考',
                style: theme.textTheme.bodySmall?.copyWith(color: error),
              ),
            ],
            for (final hint in view.savingHints) ...[
              const SizedBox(height: 6),
              Text(
                '「${hint.planTitle}」按截止日推算每月需留 '
                '¥ ${Money(hint.monthlyCents)}（仅提示，未计入）',
                style: muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 「收入预期 / 分配计划」区块的一行：名称（含笔数）+ 金额。
class _LensRow extends StatelessWidget {
  const _LensRow({
    super.key,
    required this.label,
    required this.count,
    required this.cents,
  });

  final String label;
  final int count;
  final int cents;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              count > 0 ? '$label · $count 笔' : label,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          Text(
            '¥ ${Money(cents)}',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 只读汇总卡：收入预期 / 分配计划各自一块，和下方的可编辑明细分开。
class _LensCard extends StatelessWidget {
  const _LensCard({
    required this.cardKey,
    required this.title,
    required this.subtitle,
    required this.rows,
    this.totalLabel,
    this.totalCents,
    this.totalKey,
  });

  final Key cardKey;
  final String title;
  final String subtitle;
  final List<_LensRow> rows;
  final String? totalLabel;
  final int? totalCents;
  final Key? totalKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return LedgerGlassCard(
      key: cardKey,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(subtitle, style: muted),
            const SizedBox(height: 8),
            for (final row in rows) row,
            if (totalLabel != null && totalCents != null) ...[
              const Divider(height: 14),
              Row(
                key: totalKey,
                children: [
                  Expanded(
                    child: Text(
                      totalLabel!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    '¥ ${Money(totalCents!)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const _newPlanScopeValue = '__new_plan__';

/// 「想做的支出」一行：名称 + 日期，右侧金额；点整行编辑，可删除或转分期。
class _DraftRow extends StatelessWidget {
  const _DraftRow({
    required this.draft,
    required this.onEdit,
    required this.onDelete,
    required this.onInstallment,
  });

  final SpendingPlanDraft draft;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onInstallment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      key: ValueKey('planning-draft-${draft.id}'),
      child: InkWell(
        onTap: onEdit,
        borderRadius: context.ledgerShapes.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _dateText(draft.day),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '-¥ ${Money(draft.cents)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              IconButton(
                key: ValueKey('planning-draft-installment-${draft.id}'),
                tooltip: '创建支出分期计划',
                visualDensity: VisualDensity.compact,
                onPressed: onInstallment,
                icon: const Icon(Icons.view_timeline_outlined, size: 18),
              ),
              IconButton(
                key: ValueKey('planning-draft-delete-${draft.id}'),
                tooltip: '删除这笔支出',
                visualDensity: VisualDensity.compact,
                onPressed: onDelete,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 计划实例一行：参与预算计算的一条未来事件；金额可临时改（不保存）。
class _InstanceRow extends StatelessWidget {
  const _InstanceRow({
    required this.instance,
    required this.onAdjust,
    required this.onReset,
    required this.onInstallment,
  });

  final SpendingPlanInstance instance;
  final VoidCallback onAdjust;
  final VoidCallback onReset;
  final VoidCallback? onInstallment;

  String get _kindLabel => instance.isBudget
      ? '预算'
      : switch (instance.kind) {
          SpendingNodeItemKind.income =>
            instance.isReceivable ? '待回笼' : '收入',
          SpendingNodeItemKind.expense => instance.isDebt ? '待还' : '支出',
          SpendingNodeItemKind.saving => '留存',
          SpendingNodeItemKind.transfer => '转移',
        };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inflow = instance.isInflow;
    return LedgerGlassCard(
      key: ValueKey('planning-instance-${instance.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          instance.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (instance.isOverridden) ...[
                        const SizedBox(width: 6),
                        Text(
                          '临时',
                          key: ValueKey(
                            'planning-instance-temp-${instance.id}',
                          ),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    '${_dateText(instance.day)} · $_kindLabel',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              key: ValueKey('planning-instance-amount-${instance.id}'),
              onPressed: onAdjust,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                '${inflow ? '+' : '-'}¥ ${Money(instance.cents.abs())}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: inflow
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (instance.isOverridden)
              IconButton(
                key: ValueKey('planning-instance-reset-${instance.id}'),
                tooltip: '还原金额',
                visualDensity: VisualDensity.compact,
                onPressed: onReset,
                icon: const Icon(Icons.undo_rounded, size: 18),
              ),
            if (onInstallment != null)
              IconButton(
                key: ValueKey('planning-instance-installment-${instance.id}'),
                tooltip: '创建支出分期计划',
                visualDensity: VisualDensity.compact,
                onPressed: onInstallment,
                icon: const Icon(Icons.view_timeline_outlined, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}

/// 添加 / 编辑「想做的支出」：名称、金额、日期。
class _DraftEditorDialog extends StatefulWidget {
  const _DraftEditorDialog({
    required this.today,
    this.initialTitle,
    this.initialCents,
    this.initialDay,
  });

  final DateTime today;
  final String? initialTitle;
  final int? initialCents;
  final DateTime? initialDay;

  @override
  State<_DraftEditorDialog> createState() => _DraftEditorDialogState();
}

class _DraftEditorDialogState extends State<_DraftEditorDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _amountController;
  late DateTime _day;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle ?? '');
    _amountController = TextEditingController(
      text: widget.initialCents == null
          ? ''
          : '${Money(widget.initialCents!)}',
    );
    final initial = widget.initialDay ?? widget.today;
    _day = DateTime(initial.year, initial.month, initial.day);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  int get _cents => Money.tryParse(_amountController.text.trim())?.cents ?? 0;

  Future<void> _pickDay() async {
    final today = DateTime(
      widget.today.year,
      widget.today.month,
      widget.today.day,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(today) ? today : _day,
      firstDate: today,
      lastDate: DateTime(today.year + 10),
    );
    if (picked != null && mounted) {
      setState(() => _day = DateTime(picked.year, picked.month, picked.day));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cents = _cents;
    final canSave = _titleController.text.trim().isNotEmpty && cents > 0;
    return LedgerFormDialog(
      title: const Text('想做的支出'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('planning-draft-save'),
      onConfirm: canSave
          ? () => Navigator.of(context).pop(
              SpendingPlanDraft(
                id: '',
                title: _titleController.text.trim(),
                cents: cents,
                day: _day,
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('planning-draft-title'),
            controller: _titleController,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '想买什么 / 想花在哪',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('planning-draft-amount'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '金额（元）',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('planning-draft-day'),
              onPressed: _pickDay,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(_dateText(_day)),
            ),
          ),
        ],
      ),
    );
  }
}

/// 临时改金额的结果：cents 为空表示还原成原始金额。
final class _AmountDecision {
  const _AmountDecision(this.cents);

  final int? cents;
}

/// 临时调整某条计划实例的金额（不保存，只影响这次试算）。
class _AmountOverrideDialog extends StatefulWidget {
  const _AmountOverrideDialog({
    required this.title,
    required this.initialCents,
    required this.isInflow,
    required this.canReset,
  });

  final String title;
  final int initialCents;
  final bool isInflow;
  final bool canReset;

  @override
  State<_AmountOverrideDialog> createState() => _AmountOverrideDialogState();
}

class _AmountOverrideDialogState extends State<_AmountOverrideDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${Money(widget.initialCents)}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int get _cents => Money.tryParse(_controller.text.trim())?.cents ?? 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cents = _cents;
    return LedgerFormDialog(
      title: Text('临时调整「${widget.title}」'),
      confirmLabel: '套用到试算',
      confirmKey: const ValueKey('planning-instance-save'),
      onConfirm: cents > 0
          ? () => Navigator.of(context).pop(_AmountDecision(cents))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '只影响这次试算，不会保存到计划或账本。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('planning-instance-amount-input'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: widget.isInflow ? '收入金额（元）' : '支出金额（元）',
              prefixText: '¥ ',
            ),
          ),
          if (widget.canReset) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('planning-instance-reset-confirm'),
                onPressed: () =>
                    Navigator.of(context).pop(const _AmountDecision(null)),
                child: const Text('还原成原始金额'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final class _InstallmentInput {
  const _InstallmentInput({
    required this.title,
    required this.totalCents,
    required this.count,
    required this.firstDay,
  });

  final String title;
  final int totalCents;
  final int count;
  final DateTime firstDay;
}

/// 把一笔支出拆成按月分期：填总额、期数与首期日期。
class _InstallmentDialog extends StatefulWidget {
  const _InstallmentDialog({
    required this.title,
    required this.totalCents,
    required this.firstDay,
  });

  final String title;
  final int totalCents;
  final DateTime firstDay;

  @override
  State<_InstallmentDialog> createState() => _InstallmentDialogState();
}

class _InstallmentDialogState extends State<_InstallmentDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _totalController;
  late final TextEditingController _countController;
  late DateTime _firstDay;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.title);
    _totalController = TextEditingController(text: '${Money(widget.totalCents)}');
    _countController = TextEditingController(text: '3');
    _firstDay = widget.firstDay;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _totalController.dispose();
    _countController.dispose();
    super.dispose();
  }

  int get _totalCents =>
      Money.tryParse(_totalController.text.trim())?.cents ?? 0;
  int get _count => int.tryParse(_countController.text.trim()) ?? 0;

  Future<void> _pickFirstDay() async {
    final today = DateTime(
      widget.firstDay.year,
      widget.firstDay.month,
      widget.firstDay.day,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: _firstDay,
      firstDate: today,
      lastDate: DateTime(today.year + 10),
    );
    if (picked != null && mounted) {
      setState(() => _firstDay = DateTime(picked.year, picked.month, picked.day));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = _totalCents;
    final count = _count;
    final perCents = count > 0 ? (total / count).ceil() : 0;
    final canSave =
        _titleController.text.trim().isNotEmpty && total > 0 && count >= 2;
    return LedgerFormDialog(
      title: const Text('创建支出分期计划'),
      confirmLabel: '创建',
      confirmKey: const ValueKey('planning-installment-save'),
      onConfirm: canSave
          ? () => Navigator.of(context).pop(
              _InstallmentInput(
                title: _titleController.text.trim(),
                totalCents: total,
                count: count,
                firstDay: _firstDay,
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('planning-installment-title'),
            controller: _titleController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: '名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('planning-installment-total'),
            controller: _totalController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '总额（元）',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('planning-installment-count'),
            controller: _countController,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: '期数（按月）'),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('planning-installment-first-day'),
              onPressed: _pickFirstDay,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text('首期 ${_dateText(_firstDay)}'),
            ),
          ),
          if (total > 0 && count >= 2) ...[
            const SizedBox(height: 4),
            Text(
              '每期 ¥ ${Money(perCents)}，共 $count 期。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}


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
