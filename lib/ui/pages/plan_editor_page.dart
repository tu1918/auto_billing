// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/usecases/plan_lifecycle.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan.dart';
import '../../core/money.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/page_tool.dart';
import '../adapters/plan_editor_plan_adapter.dart';
import '../adapters/recurring_event_plan_adapter.dart';
import '../../domain/plan_effects.dart';
import '../../domain/rules/report.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/planning_calendar_card.dart';

enum _PlanEditorKind { saving, spending }

enum _SavingEstimateMode { byDeadline, byMonthly, openEnded }

final class _DraftPlanItem {
  const _DraftPlanItem({
    required this.id,
    required this.title,
    required this.amountCents,
    required this.date,
  });

  final String id;
  final String title;
  final int amountCents;
  final DateTime date;
}

/// 独立的计划工作台：左侧是定义与明细，下面直接把同一时间范围的
/// 已有收支和尚未保存的草稿铺到日历上，边加边看预算是否合理。
final class PlanEditorPage extends StatefulWidget {
  const PlanEditorPage({
    super.key,
    required this.session,
    required this.initialPeriod,
    this.planId,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final String? planId;
  final VoidCallback? onChanged;

  @override
  State<PlanEditorPage> createState() => _PlanEditorPageState();
}

class _PlanEditorPageState extends State<PlanEditorPage> {
  final _titleController = TextEditingController();
  final _targetController = TextEditingController();
  final _savedController = TextEditingController();
  final _monthlyController = TextEditingController();
  late final TextEditingController _startController;
  late final TextEditingController _endController;

  _PlanEditorKind _kind = _PlanEditorKind.saving;
  _SavingEstimateMode _savingMode = _SavingEstimateMode.byDeadline;
  late DateTime _startAt;
  late DateTime _endAt;
  bool _sinkingMode = false;
  bool _openEndedHasEnd = false;
  bool _busy = false;
  int _nextDraftId = 1;
  final List<_DraftPlanItem> _items = [];

  DateTime get _today {
    final now = widget.session.now;
    return DateTime(now.year, now.month, now.day);
  }

  /// 新建只走攒钱；支出计划已经在统一的支出计划编辑器里。
  /// 只有还没迁到统一节点的旧计划，才需要在这里切换攒钱 / 支出。
  bool get _showLegacyKindToggle {
    final planId = widget.planId;
    if (planId == null) return false;
    return widget.session.planBudgetView.byId(planId) == null;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.planId == null
        ? null
        : widget.session.planView.summaryById(widget.planId!);
    final spec = existing?.plan.spec;
    final start =
        spec?.startAt ??
        (widget.initialPeriod.start.isAfter(_today)
            ? widget.initialPeriod.start
            : _today);
    _startAt = DateTime(start.year, start.month, start.day);
    _endAt = spec?.endAt ?? addClampedMonths(_startAt, 6);
    if (spec != null) {
      _titleController.text = spec.title;
      _kind = spec.targetDirection == PlanTargetDirection.inflow
          ? _PlanEditorKind.saving
          : _PlanEditorKind.spending;
      _sinkingMode = spec.sinkingMode;
      _savingMode = spec.periodicSaveCents != null
          ? _SavingEstimateMode.byMonthly
          : _SavingEstimateMode.byDeadline;
      final target =
          spec.targetCents ??
          (spec.targetDirection == PlanTargetDirection.outflow
              ? existing!.totalOutCents
              : 0);
      if (target > 0) _targetController.text = Money(target).toString();
      if (spec.periodicSaveCents case final monthly?) {
        _monthlyController.text = Money(monthly).toString();
      }
      if (existing?.funding case final funding?) {
        _savedController.text = Money(funding.savedCents).toString();
      }
    }
    _startController = TextEditingController(text: _dateText(_startAt));
    _endController = TextEditingController(text: _dateText(_endAt));
  }

  @override
  void dispose() {
    _titleController.dispose();
    _targetController.dispose();
    _savedController.dispose();
    _monthlyController.dispose();
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  int? get _targetCents {
    final money = Money.tryParse(_targetController.text);
    return money != null && money.cents > 0 ? money.cents : null;
  }

  int get _draftItemsCents =>
      _items.fold(0, (total, item) => total + item.amountCents);

  int get _needCents => _targetCents ?? _draftItemsCents;

  int get _initialSavedCents {
    final money = Money.tryParse(_savedController.text);
    return money != null && money.cents > 0 ? money.cents : 0;
  }

  int? get _monthlyRateCents {
    final money = Money.tryParse(_monthlyController.text);
    return money != null && money.cents > 0 ? money.cents : null;
  }

  int get _remainingToSave {
    final remaining = _needCents - _initialSavedCents;
    return remaining > 0 ? remaining : 0;
  }

  int get _deadlineMonths => ceilMonthsBetween(
    _startAt,
    _endAt.isBefore(_startAt) ? _startAt : _endAt,
  );

  int get _deadlineMonthlyCents => ceilDiv(_remainingToSave, _deadlineMonths);

  DateTime get _projectedFinish {
    final monthly = _monthlyRateCents;
    if (monthly == null || _remainingToSave <= 0) return _startAt;
    return addClampedMonths(_startAt, ceilDiv(_remainingToSave, monthly));
  }

  DateTime get _referenceEnd {
    if (_kind == _PlanEditorKind.saving &&
        _savingMode == _SavingEstimateMode.byMonthly) {
      return _projectedFinish;
    }
    return _endAt.isBefore(_startAt) ? _startAt : _endAt;
  }

  ReportPeriod get _referencePeriod => ReportPeriod(
    unit: ReportPeriodUnit.day,
    start: _startAt,
    end: DateTime(
      _referenceEnd.year,
      _referenceEnd.month,
      _referenceEnd.day + 1,
    ),
  );

  void _setKind(_PlanEditorKind value) {
    setState(() => _kind = value);
  }

  void _setSavingMode(_SavingEstimateMode value) {
    setState(() => _savingMode = value);
  }

  Future<void> _pickDate({required bool start}) async {
    final current = start ? _startAt : _endAt;
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(widget.session.now.year - 5),
      lastDate: DateTime(widget.session.now.year + 30, 12, 31),
      helpText: start ? '选择计划开始日' : '选择计划截止日',
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        _startAt = DateTime(picked.year, picked.month, picked.day);
        if (_endAt.isBefore(_startAt)) _endAt = _startAt;
        _startController.text = _dateText(_startAt);
        _endController.text = _dateText(_endAt);
      } else {
        _endAt = DateTime(picked.year, picked.month, picked.day);
        if (_endAt.isBefore(_startAt)) _startAt = _endAt;
        _startController.text = _dateText(_startAt);
        _endController.text = _dateText(_endAt);
      }
    });
  }

  Future<void> _addItem() async {
    final item = await showLedgerDialog<_DraftPlanItem>(
      context: context,
      builder: (_) => _PlanItemDialog(
        startAt: _startAt,
        endAt: _endAt,
        initialDate: _startAt,
        nextId: _nextDraftId,
      ),
    );
    if (item == null) return;
    setState(() {
      _items.add(item);
      _nextDraftId += 1;
    });
  }

  void _removeItem(_DraftPlanItem item) {
    setState(() => _items.remove(item));
  }

  List<PlanningCalendarEntry> get _calendarEntries {
    final entries = planningCalendarEntriesFromFlows(
      widget.session.planning.flows,
    );
    for (final item in _items) {
      entries.add(
        PlanningCalendarEntry(
          title: item.title,
          amountCents: item.amountCents,
          date: item.date,
          tone: PlanningCalendarTone.expense,
          kindLabel: '计划支出',
          tag: '草稿',
        ),
      );
    }
    if (_kind == _PlanEditorKind.saving && _remainingToSave > 0) {
      final monthly = _savingMode == _SavingEstimateMode.byDeadline
          ? _deadlineMonthlyCents
          : (_monthlyRateCents ?? 0);
      final months = monthly <= 0
          ? 0
          : (_savingMode == _SavingEstimateMode.byDeadline
                ? _deadlineMonths
                : ceilDiv(_remainingToSave, monthly));
      for (var index = 0; index < months; index++) {
        final date = addClampedMonths(_startAt, index);
        if (date.isAfter(_referenceEnd)) break;
        entries.add(
          PlanningCalendarEntry(
            title: '计划留存',
            amountCents: monthly,
            date: date,
            tone: PlanningCalendarTone.neutral,
            kindLabel: '每月预计',
            tag: '参考',
          ),
        );
      }
    }
    entries.sort((a, b) {
      final aDate = a.date;
      final bDate = b.date;
      if (aDate == null && bDate == null) return 0;
      if (aDate == null) return 1;
      if (bDate == null) return -1;
      return aDate.compareTo(bDate);
    });
    return entries;
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _showError('请填写计划名称');
      return;
    }
    if (_endAt.isBefore(_startAt)) {
      _showError('截止日不能早于开始日');
      return;
    }

    final saving = _kind == _PlanEditorKind.saving;
    final monthlyOnly = saving && _savingMode == _SavingEstimateMode.byMonthly;
    final openEnded = saving && _savingMode == _SavingEstimateMode.openEnded;
    final startText = _startController.text.trim();
    final endText = _endController.text.trim();
    if (DateTime.tryParse(startText) == null ||
        (!monthlyOnly && !openEnded && DateTime.tryParse(endText) == null)) {
      _showError('请选择有效的开始日和截止日');
      return;
    }
    if (saving && !openEnded && (_targetCents == null || _targetCents! <= 0)) {
      _showError('请填写大于 0 的攒钱目标');
      return;
    }
    if ((monthlyOnly || openEnded) &&
        (_monthlyRateCents == null || _monthlyRateCents! <= 0)) {
      _showError('请填写每月预计能攒下的金额');
      return;
    }
    if (!saving && _needCents <= 0) {
      _showError('请添加支出明细，或填写计划总预算');
      return;
    }
    if (widget.planId == null &&
        !saving &&
        !_sinkingMode &&
        _initialSavedCents > 0) {
      _showError('按期直付的计划不记录已预留；请打开提前留存');
      return;
    }

    if (openEnded) {
      setState(() => _busy = true);
      try {
        final now = widget.session.now;
        final today = DateTime(now.year, now.month, now.day);
        await createRecurringActivity(
          session: widget.session,
          title: title,
          direction: PlanBudgetDirection.inflow,
          amountCents: _monthlyRateCents!,
          unit: PlanRecurrenceUnit.month,
          interval: 1,
          firstDate: _startAt.isBefore(today) ? today : _startAt,
          endingOn: _openEndedHasEnd ? _endAt : null,
          savingPlan: true,
        );
        widget.onChanged?.call();
        if (mounted) Navigator.of(context).pop(true);
      } catch (error) {
        _showError('保存失败：$error');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    final original = widget.planId == null
        ? null
        : widget.session.planView.summaryById(widget.planId!)?.plan.spec;
    late final PlanSpec spec;
    try {
      final spendingTarget = _targetCents;
      final needsDirection =
          saving || spendingTarget != null || (!saving && _sinkingMode);
      spec = PlanSpec(
        title: title,
        startAt: _startAt,
        endAt: monthlyOnly ? null : _endAt,
        targetCents: saving
            ? _targetCents
            : (spendingTarget ??
                  ((!saving && _sinkingMode) ? _draftItemsCents : null)),
        targetDirection: !needsDirection
            ? null
            : (saving
                  ? PlanTargetDirection.inflow
                  : PlanTargetDirection.outflow),
        sinkingMode: !saving && _sinkingMode,
        periodicSaveCents: monthlyOnly ? _monthlyRateCents : null,
        fundedByBudgetId: original?.fundedByBudgetId,
        priority: original?.priority ?? PlanPriority.normal,
        collect: original?.collect ?? PlanCollect.none,
        collectCategoryId: original?.collectCategoryId,
      );
    } on ArgumentError catch (error) {
      _showError(error.message);
      return;
    }

    setState(() => _busy = true);
    try {
      if (widget.planId case final planId?) {
        if (widget.session.planBudgetView.byId(planId) != null) {
          await reviseUnifiedGoalFromEditor(
            session: widget.session,
            nodeId: planId,
            spec: spec,
          );
        } else {
          await PlanUseCase(session: widget.session).revise(planId, spec);
        }
        widget.onChanged?.call();
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }
      await createUnifiedGoalFromEditor(
        session: widget.session,
        spec: spec,
        initialSavedCents: _initialSavedCents,
        items: [
          for (final item in _items)
            PlanGoalItemInput(
              title: item.title,
              amountCents: item.amountCents,
              date: item.date,
            ),
        ],
      );
      widget.onChanged?.call();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      _showError('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 删除这个攒钱计划：连同它的明细从列表移除，已经发生的流水不变。
  Future<void> _deletePlan() async {
    final planId = widget.planId;
    if (planId == null) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这个计划？'),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('计划与明细会从列表移除；已经发生的流水不会变化。'),
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await PlanLifecycleUseCase(session: widget.session).delete(planId);
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _showError('删除失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error.toString())));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saving = _kind == _PlanEditorKind.saving;
    final monthlyOnly = saving && _savingMode == _SavingEstimateMode.byMonthly;
    final openEnded = saving && _savingMode == _SavingEstimateMode.openEnded;
    final rangeEnd = _referenceEnd;
    final pace = saving
        ? ((monthlyOnly || openEnded)
              ? _monthlyRateCents ?? 0
              : _deadlineMonthlyCents)
        : 0;

    return LedgerPageShell(
      key: const ValueKey('plan-editor-page'),
      title: widget.planId == null ? '新建攒钱计划' : '编辑攒钱计划',
      toolbar: PageToolbar(
        id: 'plan-editor-toolbar',
        pinned: const [PageTool.save],
        separatePills: true,
        itemKeys: const {PageTool.save: ValueKey('plan-editor-save')},
        disabledItems: _busy ? const {PageTool.save} : const {},
        onAction: (_) => _save(),
        menuActions: [
          if (!saving)
            PageToolMenuItem(
              key: const ValueKey('plan-add-item'),
              label: '添加明细',
              icon: Icons.playlist_add_rounded,
              enabled: !_busy,
              onTap: _addItem,
            ),
          if (widget.planId != null)
            PageToolMenuItem(
              key: const ValueKey('plan-editor-delete'),
              label: '删除计划',
              icon: Icons.delete_outline,
              enabled: !_busy,
              onTap: _deletePlan,
            ),
        ],
      ),
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          context.ledgerSpacing.pagePadding,
          contentTopInset + 4,
          context.ledgerSpacing.pagePadding,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          saving ? '攒钱计划' : '支出计划',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Text(
                        '¥ ${Money(_needCents)}',
                        key: const ValueKey('plan-editor-total'),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    saving
                        ? (_remainingToSave == 0
                              ? '已有留存已覆盖目标'
                              : '还需攒 ¥ ${Money(_remainingToSave)}')
                        : '${_items.length} 笔明细'
                              '${_targetCents == null ? ' · 预算随明细自动汇总' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('plan-editor-title'),
                    controller: _titleController,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: '计划名称'),
                  ),
                  if (_showLegacyKindToggle) ...[
                    const SizedBox(height: 16),
                    LedgerSegmentedButton<_PlanEditorKind>(
                      controlKey: const ValueKey('plan-editor-kind'),
                      segments: const [
                        ButtonSegment(
                          value: _PlanEditorKind.saving,
                          label: Text('攒钱计划'),
                        ),
                        ButtonSegment(
                          value: _PlanEditorKind.spending,
                          label: Text('支出计划'),
                        ),
                      ],
                      selected: {_kind},
                      onSelectionChanged: (selection) =>
                          _setKind(selection.single),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('时间范围', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _PlanDateField(
                          fieldKey: const ValueKey('plan-editor-start'),
                          label: '开始',
                          controller: _startController,
                          onTap: () => _pickDate(start: true),
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() {
                              _startAt = value;
                              if (_endAt.isBefore(_startAt)) {
                                _endAt = _startAt;
                                _endController.text = _dateText(_endAt);
                              }
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (!monthlyOnly && (!openEnded || _openEndedHasEnd))
                        Expanded(
                          child: _PlanDateField(
                            fieldKey: const ValueKey('plan-editor-end'),
                            label: saving ? '目标日' : '截止日',
                            controller: _endController,
                            onTap: () => _pickDate(start: false),
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() {
                                _endAt = value;
                                if (_startAt.isAfter(_endAt)) {
                                  _startAt = _endAt;
                                  _startController.text = _dateText(_startAt);
                                }
                              });
                            },
                          ),
                        ),
                    ],
                  ),
                  if (saving) ...[
                    const SizedBox(height: 14),
                    LedgerSegmentedButton<_SavingEstimateMode>(
                      controlKey: const ValueKey('plan-editor-saving-mode'),
                      segments: const [
                        ButtonSegment(
                          value: _SavingEstimateMode.byDeadline,
                          label: Text('按目标日'),
                        ),
                        ButtonSegment(
                          value: _SavingEstimateMode.byMonthly,
                          label: Text('按月攒'),
                        ),
                        ButtonSegment(
                          value: _SavingEstimateMode.openEnded,
                          label: Text('无目标'),
                        ),
                      ],
                      selected: {_savingMode},
                      onSelectionChanged: (selection) =>
                          _setSavingMode(selection.single),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      openEnded
                          ? '无目标存钱：每月存 ¥ ${Money(_monthlyRateCents ?? 0)}，不计算达成日。'
                          : monthlyOnly
                          ? (_remainingToSave == 0
                                ? '按当前留存已经达成目标。'
                                : '按每月 ¥ ${Money(_monthlyRateCents ?? 0)} '
                                      '预计 ${_dateText(_projectedFinish)} 达成。')
                          : '到 ${_dateText(_endAt)} 约 $_deadlineMonths 期，'
                                '每月需留 ¥ ${Money(_deadlineMonthlyCents)}。',
                      key: const ValueKey('plan-editor-pace'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (saving)
            _SavingDetailsCard(
              targetController: _targetController,
              savedController: _savedController,
              monthlyController: _monthlyController,
              monthlyOnly: monthlyOnly,
              openEnded: openEnded,
              openEndedHasEnd: _openEndedHasEnd,
              onOpenEndedHasEndChanged: (value) =>
                  setState(() => _openEndedHasEnd = value),
              editing: widget.planId != null,
              onChanged: () => setState(() {}),
            )
          else
            _SpendingDetailsCard(
              targetController: _targetController,
              savedController: _savedController,
              items: _items,
              draftTotalCents: _draftItemsCents,
              sinkingMode: _sinkingMode,
              editing: widget.planId != null,
              onChanged: () => setState(() {}),
              onSinkingChanged: (value) => setState(() => _sinkingMode = value),
              onAddItem: _addItem,
              onRemoveItem: _removeItem,
            ),
          const SizedBox(height: 16),
          PlanningCalendarCard(
            period: _referencePeriod,
            entries: _calendarEntries,
            today: widget.session.now,
            title: '参考收支日历',
            caption:
                '${_dateText(_startAt)} 至 ${_dateText(rangeEnd)}'
                ' · 草稿明细和计划留存会立即出现在日历中',
          ),
          if (saving &&
              _savingMode == _SavingEstimateMode.byDeadline &&
              pace > 0) ...[
            const SizedBox(height: 12),
            Text(
              '提示：实际每月能攒下的钱，可以在计划的「每月计划留存」里调整；'
              '这里先用目标差额 ÷ 剩余期数给出参考。',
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

final class _SavingDetailsCard extends StatelessWidget {
  const _SavingDetailsCard({
    required this.targetController,
    required this.savedController,
    required this.monthlyController,
    required this.monthlyOnly,
    required this.openEnded,
    required this.openEndedHasEnd,
    required this.onOpenEndedHasEndChanged,
    required this.editing,
    required this.onChanged,
  });

  final TextEditingController targetController;
  final TextEditingController savedController;
  final TextEditingController monthlyController;
  final bool monthlyOnly;
  final bool openEnded;
  final bool openEndedHasEnd;
  final ValueChanged<bool> onOpenEndedHasEndChanged;
  final bool editing;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('攒钱节奏', style: theme.textTheme.titleMedium),
            if (openEnded) ...[
              const SizedBox(height: 6),
              LedgerSwitchListTile(
                key: const ValueKey('plan-editor-open-ended-end'),
                contentPadding: EdgeInsets.zero,
                title: const Text('设置结束日'),
                subtitle: const Text('不设结束日就一直按每月金额存下去'),
                value: openEndedHasEnd,
                onChanged: onOpenEndedHasEndChanged,
              ),
            ],
            const SizedBox(height: 14),
            if (!openEnded)
              TextFormField(
                key: const ValueKey('plan-editor-target'),
                controller: targetController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '目标金额',
                  prefixText: '¥ ',
                ),
                onChanged: (_) => onChanged(),
              ),
            if (monthlyOnly || openEnded) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('plan-editor-periodic'),
                controller: monthlyController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '每月预计能攒',
                  prefixText: '¥ ',
                ),
                onChanged: (_) => onChanged(),
              ),
            ],
            if (!editing && !openEnded) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('plan-editor-initial-saved'),
                controller: savedController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '已经攒下（可选）',
                  prefixText: '¥ ',
                ),
                onChanged: (_) => onChanged(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _SpendingDetailsCard extends StatelessWidget {
  const _SpendingDetailsCard({
    required this.targetController,
    required this.savedController,
    required this.items,
    required this.draftTotalCents,
    required this.sinkingMode,
    required this.editing,
    required this.onChanged,
    required this.onSinkingChanged,
    required this.onAddItem,
    required this.onRemoveItem,
  });

  final TextEditingController targetController;
  final TextEditingController savedController;
  final List<_DraftPlanItem> items;
  final int draftTotalCents;
  final bool sinkingMode;
  final bool editing;
  final VoidCallback onChanged;
  final ValueChanged<bool> onSinkingChanged;
  final Future<void> Function() onAddItem;
  final ValueChanged<_DraftPlanItem> onRemoveItem;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final targetMoney = Money.tryParse(targetController.text);
    final explicitTarget = targetMoney != null && targetMoney.cents > 0
        ? targetMoney.cents
        : null;
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('支出明细', style: theme.textTheme.titleMedium),
                ),
                IconButton(
                  key: const ValueKey('plan-add-item'),
                  tooltip: '添加一笔支出',
                  onPressed: onAddItem,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
            if (items.isEmpty && !editing)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: context.ledgerShapes.circular(12),
                ),
                child: const Text('还没有支出明细。'),
              )
            else ...[
              const SizedBox(height: 12),
              for (final (index, item) in items.indexed) ...[
                if (index > 0) const Divider(height: 1),
                ListTile(
                  key: ValueKey('plan-draft-item:${item.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.title),
                  subtitle: Text(_dateText(item.date)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '¥ ${Money(item.amountCents)}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        tooltip: '移除',
                        onPressed: () => onRemoveItem(item),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Text('明细合计', style: theme.textTheme.bodyMedium),
                  const Spacer(),
                  Text(
                    '¥ ${Money(draftTotalCents)}',
                    key: const ValueKey('plan-draft-total'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (explicitTarget != null && explicitTarget != draftTotalCents)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    explicitTarget > draftTotalCents
                        ? '离总预算还差 ¥ ${Money(explicitTarget - draftTotalCents)}'
                        : '明细已超出总预算 ¥ ${Money(draftTotalCents - explicitTarget)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: explicitTarget > draftTotalCents
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.error,
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 14),
            TextFormField(
              key: const ValueKey('plan-editor-target'),
              controller: targetController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '总预算（可选）',
                prefixText: '¥ ',
              ),
              onChanged: (_) => onChanged(),
            ),
            const SizedBox(height: 8),
            LedgerSwitchListTile(
              key: const ValueKey('plan-editor-sinking'),
              controlKey: const ValueKey('plan-editor-sinking-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('提前从日常预算留存'),
              subtitle: const Text('在计划用钱前分月准备'),
              value: sinkingMode,
              onChanged: onSinkingChanged,
            ),
            if (sinkingMode && !editing) ...[
              const SizedBox(height: 8),
              TextFormField(
                key: const ValueKey('plan-editor-initial-saved'),
                controller: savedController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '已经预留（可选）',
                  prefixText: '¥ ',
                ),
                onChanged: (_) => onChanged(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _PlanDateField extends StatefulWidget {
  const _PlanDateField({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.onTap,
    required this.onChanged,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final VoidCallback onTap;
  final ValueChanged<DateTime?> onChanged;

  @override
  State<_PlanDateField> createState() => _PlanDateFieldState();
}

class _PlanDateFieldState extends State<_PlanDateField> {
  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: widget.fieldKey,
      controller: widget.controller,
      keyboardType: TextInputType.datetime,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: 'YYYY-MM-DD',
        suffixIcon: IconButton(
          tooltip: '选择日期',
          onPressed: widget.onTap,
          icon: const Icon(Icons.calendar_today_outlined),
        ),
      ),
      onChanged: (raw) {
        final value = DateTime.tryParse(raw.trim());
        if (value != null) widget.onChanged(value);
      },
    );
  }
}

final class _PlanItemDialog extends StatefulWidget {
  const _PlanItemDialog({
    required this.startAt,
    required this.endAt,
    required this.initialDate,
    required this.nextId,
  });

  final DateTime startAt;
  final DateTime endAt;
  final DateTime initialDate;
  final int nextId;

  @override
  State<_PlanItemDialog> createState() => _PlanItemDialogState();
}

class _PlanItemDialogState extends State<_PlanItemDialog> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  late final TextEditingController _dateController;
  late DateTime _date;

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate;
    _dateController = TextEditingController(text: _dateText(_date));
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleController.text.trim();
    final money = Money.tryParse(_amountController.text);
    final parsedDate = DateTime.tryParse(_dateController.text.trim());
    if (title.isEmpty || money == null || money.cents <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请填写名称和大于 0 的金额')));
      return;
    }
    if (parsedDate == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择有效日期')));
      return;
    }
    _date = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);
    if (_date.isBefore(widget.startAt) || _date.isAfter(widget.endAt)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('日期要落在计划时间范围内')));
      return;
    }
    Navigator.of(context).pop(
      _DraftPlanItem(
        id: 'draft-${widget.nextId}',
        title: title,
        amountCents: money.cents,
        date: _date,
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: widget.startAt,
      lastDate: widget.endAt,
      helpText: '选择这笔支出的日期',
    );
    if (picked == null) return;
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
      _dateController.text = _dateText(_date);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: const Text('添加支出明细'),
      confirmLabel: '加入',
      confirmKey: const ValueKey('plan-item-save'),
      onConfirm: _submit,
      contentWidth: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const ValueKey('plan-item-title'),
              controller: _titleController,
              autofocus: true,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('plan-item-amount'),
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '金额',
                prefixText: '¥ ',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('plan-item-date'),
              controller: _dateController,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: '日期',
                hintText: 'YYYY-MM-DD',
                suffixIcon: IconButton(
                  tooltip: '选择日期',
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                ),
              ),
              onChanged: (raw) {
                final parsed = DateTime.tryParse(raw.trim());
                if (parsed != null) {
                  setState(
                    () =>
                        _date = DateTime(parsed.year, parsed.month, parsed.day),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
