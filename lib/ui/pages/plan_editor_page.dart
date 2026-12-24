// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/usecases/plan_lifecycle.dart';
import '../../application/usecases/plan_saving.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan.dart';
import '../../core/money.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/page_tool.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/plan_effects.dart';
import '../../domain/rules/report.dart';
import '../adapters/plan_editor_plan_adapter.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/planning_calendar_card.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/saving_deposit_dialog.dart';

enum _PlanEditorKind { saving, spending }

/// 攒钱计划的三种形态：目标攒 / 固定每月攒 / 随意攒。
enum _SavingPlanMode { goal, fixedMonthly, free }

/// 固定攒的「每月攒多少钱」从哪里占用。
enum _SavingSourceMode { none, single, multi }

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

final class _SourceCandidate {
  const _SourceCandidate(this.node, this.consumableCents);

  final PlanBudgetNode node;
  final int consumableCents;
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
    this.createMode,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final String? planId;
  final VoidCallback? onChanged;

  /// 新建攒钱计划时由底部弹层选好的形态；编辑时由已有数据推断。
  final SavingPlanCreateMode? createMode;

  @override
  State<PlanEditorPage> createState() => _PlanEditorPageState();
}

class _PlanEditorPageState extends State<PlanEditorPage> {
  final _titleController = TextEditingController();
  final _targetController = TextEditingController();
  final _savedController = TextEditingController();
  final _monthlyController = TextEditingController();

  _PlanEditorKind _kind = _PlanEditorKind.saving;
  _SavingPlanMode _savingMode = _SavingPlanMode.goal;
  _SavingSourceMode _sourceMode = _SavingSourceMode.none;
  String? _sourceSingleId;
  final Set<String> _sourceMultiIds = {};
  bool _autoSave = false;
  late DateTime _startAt;
  late DateTime _endAt;
  bool _sinkingMode = false;
  bool _busy = false;
  int _nextDraftId = 1;
  final List<_DraftPlanItem> _items = [];

  DateTime get _today {
    final now = widget.session.now;
    return DateTime(now.year, now.month, now.day);
  }

  bool get _isUnifiedPlan {
    final planId = widget.planId;
    return planId != null && widget.session.planBudgetView.byId(planId) != null;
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
    final node = widget.planId == null
        ? null
        : widget.session.planBudgetView.byId(widget.planId!);
    final policy = widget.planId == null
        ? null
        : widget.session.planSemantics.of(widget.planId!);
    final start =
        node?.period.start ??
        spec?.startAt ??
        (widget.initialPeriod.start.isAfter(_today)
            ? widget.initialPeriod.start
            : _today);
    _startAt = DateTime(start.year, start.month, start.day);
    _endAt =
        node?.period.end ?? spec?.endAt ?? addClampedMonths(_startAt, 6);
    if (node != null || spec != null) {
      _titleController.text = node?.title ?? spec!.title;
    }
    if (spec != null) {
      // 没有目标金额的攒钱计划（随意攒 / 无目标固定攒）方向为空，但语义仍
      // 标明它是攒钱计划，不能被当成支出计划。
      final isSaving =
          spec.targetDirection == PlanTargetDirection.inflow ||
          policy?.savingPlan == true ||
          (node?.direction == PlanBudgetDirection.inflow &&
              policy?.usage == PlanUsage.goal);
      _kind = isSaving ? _PlanEditorKind.saving : _PlanEditorKind.spending;
      _sinkingMode = spec.sinkingMode;
    }
    if (widget.planId == null) {
      _savingMode = switch (widget.createMode) {
        SavingPlanCreateMode.goal => _SavingPlanMode.goal,
        SavingPlanCreateMode.fixedMonthly => _SavingPlanMode.fixedMonthly,
        SavingPlanCreateMode.free => _SavingPlanMode.free,
        null => _SavingPlanMode.goal,
      };
    } else if (_kind == _PlanEditorKind.saving) {
      final target = policy?.goalTargetCents ?? spec?.targetCents;
      if (target != null && target > 0) {
        _savingMode = _SavingPlanMode.goal;
        _targetController.text = Money(target).toString();
      } else if ((policy?.periodicSaveCents ?? spec?.periodicSaveCents) !=
          null) {
        _savingMode = _SavingPlanMode.fixedMonthly;
      } else if (policy?.savingPlan == true) {
        _savingMode = _SavingPlanMode.free;
      } else if (spec?.periodicSaveCents != null) {
        _savingMode = _SavingPlanMode.fixedMonthly;
      } else {
        _savingMode = _PlanEditorKind.saving == _kind
            ? _SavingPlanMode.goal
            : _SavingPlanMode.goal;
      }
      final monthly =
          policy?.periodicSaveCents ?? spec?.periodicSaveCents ?? 0;
      if (_savingMode == _SavingPlanMode.fixedMonthly && monthly > 0) {
        _monthlyController.text = Money(monthly).toString();
      }
      final saved = widget.planId == null
          ? 0
          : widget.session.planSavingLedger.savedCentsOf(widget.planId!);
      if (saved > 0) _savedController.text = Money(saved).toString();
      _autoSave = policy?.savingAuto ?? false;
      final sources = policy?.savingSourceBudgets ?? const <String, int>{};
      if (sources.length == 1) {
        _sourceMode = _SavingSourceMode.single;
        _sourceSingleId = sources.keys.first;
      } else if (sources.length > 1) {
        _sourceMode = _SavingSourceMode.multi;
        _sourceMultiIds.addAll(sources.keys);
      }
    }
    if (widget.planId != null && _isUnifiedPlan && _autoSave) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runAutoSave());
    }
  }

  Future<void> _runAutoSave() async {
    final planId = widget.planId;
    if (planId == null) return;
    try {
      final created = await PlanSavingUseCase(
        session: widget.session,
      ).autoSaveDue(goalId: planId);
      if (!mounted) return;
      if (created > 0) {
        setState(() {
          final saved = widget.session.planSavingLedger.savedCentsOf(planId);
          _savedController.text = saved > 0 ? Money(saved).toString() : '';
        });
        widget.onChanged?.call();
      }
    } catch (_) {
      // 自动攒失败不打断编辑页打开。
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _targetController.dispose();
    _savedController.dispose();
    _monthlyController.dispose();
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

  int get _deadlineMonths {
    final end = _endAt.isBefore(_startAt) ? _startAt : _endAt;
    final months = ceilMonthsBetween(_startAt, end);
    return months < 1 ? 1 : months;
  }

  /// 目标攒的每月攒钱金额：目标差额 ÷ 剩余期数。
  int get _deadlineMonthlyCents => ceilDiv(_remainingToSave, _deadlineMonths);

  /// 当前形态下每月固定攒的钱：目标攒按目标反算，固定攒取手填金额。
  int get _fixedMonthlyCents => _savingMode == _SavingPlanMode.goal
      ? _deadlineMonthlyCents
      : (_monthlyRateCents ?? 0);

  DateTime get _referenceEnd {
    if (_kind == _PlanEditorKind.saving && _endAt.isAfter(_startAt)) {
      return _endAt;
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

  /// 一个日历里选完整时间段：开始日和结束日一起确定。
  Future<void> _pickRange() async {
    final now = widget.session.now;
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: _startAt, end: _endAt),
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 30, 12, 31),
      helpText: _savingMode == _SavingPlanMode.goal
          ? '选择开始日与目标日'
          : '选择计划时间段',
    );
    if (picked == null) return;
    setState(() {
      _startAt = DateTime(
        picked.start.year,
        picked.start.month,
        picked.start.day,
      );
      _endAt = DateTime(picked.end.year, picked.end.month, picked.end.day);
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

  /// 可被攒钱占用的支出计划：自己负责的平摊预算。
  List<_SourceCandidate> get _sourceCandidates {
    final view = widget.session.planBudgetView;
    final usecase = PlanSavingUseCase(session: widget.session);
    final result = <_SourceCandidate>[];
    for (final node in view.nodes) {
      if (node.direction != PlanBudgetDirection.outflow) continue;
      if (node.id == widget.planId) continue;
      if (widget.session.planSemantics.of(node.id)?.usage == PlanUsage.due) {
        continue;
      }
      final consumable = usecase.consumableBudgetCents(node.id);
      if (consumable <= 0) continue;
      result.add(_SourceCandidate(node, consumable));
    }
    result.sort((a, b) => a.node.title.compareTo(b.node.title));
    return result;
  }

  /// 把每月攒钱金额按顺序摊到选中的来源计划预算上，每个计划最多占用它还能
  /// 占的部分。
  Map<String, int> _allocateSources(
    Iterable<String> ids,
    int monthlyCents,
  ) {
    if (monthlyCents <= 0) return const {};
    final candidates = {
      for (final item in _sourceCandidates) item.node.id: item.consumableCents,
    };
    final result = <String, int>{};
    var remaining = monthlyCents;
    for (final id in ids) {
      if (remaining <= 0) break;
      final consumable = candidates[id] ?? 0;
      if (consumable <= 0) continue;
      final take = remaining < consumable ? remaining : consumable;
      result[id] = take;
      remaining -= take;
    }
    return result;
  }

  Map<String, int> _resolveSourceBudgets(int monthlyCents) {
    switch (_sourceMode) {
      case _SavingSourceMode.none:
        return const {};
      case _SavingSourceMode.single:
        final id = _sourceSingleId;
        if (id == null || monthlyCents <= 0) return const {};
        return {id: monthlyCents};
      case _SavingSourceMode.multi:
        final ordered = [
          for (final item in _sourceCandidates)
            if (_sourceMultiIds.contains(item.node.id)) item.node.id,
        ];
        return _allocateSources(ordered, monthlyCents);
    }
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
    if (_kind == _PlanEditorKind.saving &&
        _savingMode == _SavingPlanMode.goal &&
        _remainingToSave > 0) {
      final monthly = _deadlineMonthlyCents;
      for (var index = 0; index < _deadlineMonths; index++) {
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
    final saving = _kind == _PlanEditorKind.saving;
    if (!saving) {
      await _saveSpending(title);
      return;
    }
    if (_isUnifiedPlan || widget.planId == null) {
      await _saveSavingUnified(title);
    } else {
      await _saveSavingLegacy(title);
    }
  }

  Future<void> _saveSavingUnified(String title) async {
    final mode = _savingMode;
    final goal = mode == _SavingPlanMode.goal;
    if (goal) {
      if (_endAt.isBefore(_startAt)) {
        _showError('目标日不能早于开始日');
        return;
      }
      if (_targetCents == null) {
        _showError('请填写大于 0 的目标金额');
        return;
      }
    }
    final monthly = _fixedMonthlyCents;
    if (mode != _SavingPlanMode.free && monthly <= 0) {
      _showError(
        goal ? '目标金额已达成，或目标日还需要更晚' : '请填写每月攒钱金额',
      );
      return;
    }
    final sources = _resolveSourceBudgets(monthly);
    setState(() => _busy = true);
    try {
      if (widget.planId case final planId?) {
        final spec = PlanSpec(
          title: title,
          startAt: _startAt,
          endAt: goal ? _endAt : null,
          targetCents: goal ? _targetCents : null,
          targetDirection: goal ? PlanTargetDirection.inflow : null,
        );
        await reviseUnifiedGoalFromEditor(
          session: widget.session,
          nodeId: planId,
          spec: spec,
          periodicSaveCents: mode == _SavingPlanMode.free ? null : monthly,
          savingPlan: true,
          savingAuto: mode == _SavingPlanMode.free ? false : _autoSave,
          savingSourceBudgets: sources,
        );
        if (mode != _SavingPlanMode.free && _autoSave) {
          await PlanSavingUseCase(
            session: widget.session,
          ).autoSaveDue(goalId: planId);
        }
        widget.onChanged?.call();
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }
      final createdId = await createUnifiedSavingPlan(
        session: widget.session,
        title: title,
        mode: switch (mode) {
          _SavingPlanMode.goal => SavingPlanCreateMode.goal,
          _SavingPlanMode.fixedMonthly => SavingPlanCreateMode.fixedMonthly,
          _SavingPlanMode.free => SavingPlanCreateMode.free,
        },
        startAt: _startAt,
        endAt: goal ? _endAt : null,
        targetCents: goal ? _targetCents : null,
        monthlyCents: mode == _SavingPlanMode.free ? null : monthly,
        initialSavedCents: _initialSavedCents,
        autoSave: mode != _SavingPlanMode.free && _autoSave,
        sourceBudgets: sources,
      );
      if (mode != _SavingPlanMode.free && _autoSave) {
        await PlanSavingUseCase(
          session: widget.session,
        ).autoSaveDue(goalId: createdId);
      }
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

  Future<void> _saveSavingLegacy(String title) async {
    final mode = _savingMode;
    final monthly = _fixedMonthlyCents;
    final goal = mode == _SavingPlanMode.goal;
    late final PlanSpec spec;
    try {
      spec = PlanSpec(
        title: title,
        startAt: _startAt,
        endAt: goal ? _endAt : null,
        targetCents: goal ? _targetCents : null,
        targetDirection: mode == _SavingPlanMode.free
            ? null
            : PlanTargetDirection.inflow,
        periodicSaveCents: mode == _SavingPlanMode.fixedMonthly
            ? _monthlyRateCents
            : null,
      );
    } on ArgumentError catch (error) {
      _showError(error.message);
      return;
    }
    if (mode != _SavingPlanMode.free && monthly <= 0) {
      _showError('请填写每月攒钱金额');
      return;
    }
    setState(() => _busy = true);
    try {
      if (widget.planId case final planId?) {
        await PlanUseCase(session: widget.session).revise(planId, spec);
        widget.onChanged?.call();
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }
      await createUnifiedGoalFromEditor(
        session: widget.session,
        spec: spec,
        initialSavedCents: _initialSavedCents,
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

  Future<void> _saveSpending(String title) async {
    if (_endAt.isBefore(_startAt)) {
      _showError('截止日不能早于开始日');
      return;
    }
    final spendingTarget = _targetCents;
    final needsDirection =
        spendingTarget != null || (!_sinkingMode ? false : true);
    late final PlanSpec spec;
    final original = widget.planId == null
        ? null
        : widget.session.planView.summaryById(widget.planId!)?.plan.spec;
    try {
      spec = PlanSpec(
        title: title,
        startAt: _startAt,
        endAt: _endAt,
        targetCents:
            spendingTarget ?? (_sinkingMode ? _draftItemsCents : null),
        targetDirection: !needsDirection ? null : PlanTargetDirection.outflow,
        sinkingMode: _sinkingMode,
        fundedByBudgetId: original?.fundedByBudgetId,
        priority: original?.priority ?? PlanPriority.normal,
        collect: original?.collect ?? PlanCollect.none,
        collectCategoryId: original?.collectCategoryId,
      );
    } on ArgumentError catch (error) {
      _showError(error.message);
      return;
    }
    if (_needCents <= 0) {
      _showError('请添加支出明细，或填写计划总预算');
      return;
    }
    if (widget.planId == null && !_sinkingMode && _initialSavedCents > 0) {
      _showError('按期直付的计划不记录已预留；请打开提前留存');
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

  /// 攒一笔：手动从某个支出计划的预算里调一部分到攒钱计划。
  Future<void> _depositOne() async {
    final planId = widget.planId;
    if (planId == null) return;
    final ok = await showSavingDepositDialog(
      context,
      session: widget.session,
      goalId: planId,
    );
    if (!ok || !mounted) return;
    setState(() {
      final saved = widget.session.planSavingLedger.savedCentsOf(planId);
      _savedController.text = saved > 0 ? Money(saved).toString() : '';
    });
    widget.onChanged?.call();
  }

  Widget _bottomGlassAction() {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: LedgerPageShell.horizontalPadOf(context),
        bottom: MediaQuery.paddingOf(context).bottom + 8,
      ),
      child: Align(
        heightFactor: 1,
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: '攒一笔',
          child: GlassIconButton(
            key: const ValueKey('plan-save-one'),
            icon: const Icon(Icons.savings_outlined),
            size: 56,
            iconSize: 24,
            iconColor: theme.colorScheme.onSurface,
            semanticLabel: '攒一笔',
            onPressed: _busy ? () {} : _depositOne,
            quality: ledgerGlassQualityOf(context),
            settings: ledgerTraySurfaceSettingsOf(
              context,
              tint: theme.colorScheme.surfaceContainerLowest,
            ),
          ),
        ),
      ),
    );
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
    final goal = saving && _savingMode == _SavingPlanMode.goal;
    final fixedMonthly =
        saving && _savingMode == _SavingPlanMode.fixedMonthly;
    final free = saving && _savingMode == _SavingPlanMode.free;
    final monthly = _fixedMonthlyCents;
    final saved = widget.planId == null
        ? _initialSavedCents
        : widget.session.planSavingLedger.savedCentsOf(widget.planId!);
    final headerAmount = !saving
        ? '¥ ${Money(_needCents)}'
        : goal
        ? '¥ ${Money(_needCents)}'
        : fixedMonthly
        ? '每月 ¥ ${Money(monthly)}'
        : '已攒 ¥ ${Money(saved)}';
    final headerHint = !saving
        ? '${_items.length} 笔明细'
              '${_targetCents == null ? ' · 预算随明细自动汇总' : ''}'
        : goal
        ? [
            if (saved > 0) '已攒 ¥ ${Money(saved)}',
            if (_remainingToSave == 0)
              '已有留存已覆盖目标'
            else
              '还需攒 ¥ ${Money(_remainingToSave)}',
          ].join(' · ')
        : fixedMonthly
        ? '固定每月攒，不设目标金额'
        : '想攒多少攒多少，用「攒一笔」随时攒';

    return LedgerPageShell(
      key: const ValueKey('plan-editor-page'),
      title: widget.planId == null ? '新建攒钱计划' : '编辑攒钱计划',
      bottomBar: saving && widget.planId != null
          ? _bottomGlassAction()
          : null,
      toolbar: PageToolbar(
        id: 'plan-editor-toolbar',
        pinned: const [PageTool.save],
        separatePills: true,
        itemKeys: const {PageTool.save: ValueKey('plan-editor-save')},
        disabledItems: _busy ? const {PageTool.save} : const {},
        onAction: (_) => _save(),
        menuActions: [
          if (saving && widget.planId != null)
            PageToolMenuItem(
              key: const ValueKey('plan-editor-deposit'),
              label: '攒一笔',
              icon: Icons.savings_outlined,
              enabled: !_busy,
              onTap: _depositOne,
            ),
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
              destructive: true,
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
          LedgerPageShell.bottomInsetOf(context) +
              (saving && widget.planId != null ? 72 : 0),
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
                          !saving
                              ? '支出计划'
                              : goal
                              ? '攒钱计划 · 目标攒'
                              : fixedMonthly
                              ? '攒钱计划 · 固定攒'
                              : '攒钱计划 · 随意攒',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Text(
                        headerAmount,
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
                    headerHint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('plan-editor-title'),
                    controller: _titleController,
                    autofocus: widget.planId == null,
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
          if (!free) ...[
            const SizedBox(height: 16),
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (goal || !saving) ...[
                      Text('时间范围', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 14),
                      _PlanRangeField(
                        fieldKey: const ValueKey('plan-editor-range'),
                        start: _startAt,
                        end: _endAt,
                        onTap: _pickRange,
                      ),
                    ] else ...[
                      Text('攒钱节奏', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(
                        '从 ${_dateText(_startAt)} 起长期攒，没有目标日和截止日。',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (goal) ...[
                      const SizedBox(height: 10),
                      Text(
                        _remainingToSave == 0
                            ? '按当前已攒已经达成目标。'
                            : '到 ${_dateText(_endAt)} 共 $_deadlineMonths 期，'
                                  '每月攒 ¥ ${Money(_deadlineMonthlyCents)}。',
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
            _savingDetails(context, goal: goal, fixedMonthly: fixedMonthly),
          ] else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                '从 ${_dateText(_startAt)} 起长期攒，没有目标金额和固定月额；'
                '需要时用「攒一笔」从计划预算里攒进来。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (!saving) ...[
            const SizedBox(height: 16),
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
          ],
          if (goal) ...[
            const SizedBox(height: 16),
            PlanningCalendarCard(
              period: _referencePeriod,
              entries: _calendarEntries,
              today: widget.session.now,
              title: '参考收支日历',
              caption:
                  '${_dateText(_startAt)} 至 ${_dateText(_referenceEnd)}'
                  ' · 计划留存会立即出现在日历中',
            ),
          ],
        ],
      ),
    );
  }

  Widget _savingDetails(
    BuildContext context, {
    required bool goal,
    required bool fixedMonthly,
  }) {
    final theme = Theme.of(context);
    final monthly = _fixedMonthlyCents;
    final editing = widget.planId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LedgerGlassCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('攒钱金额', style: theme.textTheme.titleMedium),
                const SizedBox(height: 14),
                if (goal) ...[
                  TextFormField(
                    key: const ValueKey('plan-editor-target'),
                    controller: _targetController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '目标金额',
                      prefixText: '¥ ',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (!editing) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('plan-editor-initial-saved'),
                      controller: _savedController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: '目前已攒',
                        prefixText: '¥ ',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    '每月攒 ¥ ${Money(monthly)}'
                    '${_remainingToSave > 0 ? '（目标差额 ÷ $_deadlineMonths 期）' : ''}',
                    key: const ValueKey('plan-editor-monthly-computed'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ] else ...[
                  TextFormField(
                    key: const ValueKey('plan-editor-periodic'),
                    controller: _monthlyController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '每月攒',
                      prefixText: '¥ ',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
                if (goal || fixedMonthly) ...[
                  const SizedBox(height: 8),
                  LedgerSwitchListTile(
                    key: const ValueKey('plan-editor-auto-save'),
                    controlKey: const ValueKey('plan-editor-auto-save-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('每月自动攒'),
                    subtitle: const Text('到期月份自动从来源预算占用并记入已攒'),
                    value: _autoSave,
                    onChanged: (value) => setState(() => _autoSave = value),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (goal || fixedMonthly) ...[
          const SizedBox(height: 16),
          _sourceCard(context, monthly: monthly),
        ],
      ],
    );
  }

  Widget _sourceCard(BuildContext context, {required int monthly}) {
    final theme = Theme.of(context);
    final candidates = _sourceCandidates;
    final selected = _resolveSourceBudgets(monthly);
    final allocated = selected.values.fold<int>(0, (sum, cents) => sum + cents);
    final singleConsumable = _sourceSingleId == null
        ? 0
        : _allocateSources([_sourceSingleId!], monthly)[_sourceSingleId!] ?? 0;
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('攒钱金额来源', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '每月攒的钱可以从支出计划的预算里占用，直接从对应计划里扣掉。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LedgerSegmentedButton<_SavingSourceMode>(
              controlKey: const ValueKey('plan-editor-source-mode'),
              segments: const [
                ButtonSegment(
                  value: _SavingSourceMode.none,
                  label: Text('不占用'),
                ),
                ButtonSegment(
                  value: _SavingSourceMode.single,
                  label: Text('一个计划'),
                ),
                ButtonSegment(
                  value: _SavingSourceMode.multi,
                  label: Text('批量调整'),
                ),
              ],
              selected: {_sourceMode},
              onSelectionChanged: (selection) => setState(
                () => _sourceMode = selection.first,
              ),
            ),
            const SizedBox(height: 12),
            if (candidates.isEmpty)
              Text(
                '还没有可占用的支出计划预算。',
                key: const ValueKey('plan-editor-source-empty'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else if (_sourceMode == _SavingSourceMode.single)
              LedgerSelect<String>(
                key: const ValueKey('plan-editor-source-single'),
                initialValue: _sourceSingleId,
                items: [
                  for (final item in candidates)
                    LedgerSelectItem(
                      value: item.node.id,
                      label:
                          '${item.node.title}（可占用 ¥ ${Money(item.consumableCents)}）',
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _sourceSingleId = value ?? _sourceSingleId),
                decoration: const InputDecoration(
                  labelText: '来源计划',
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                ),
              )
            else if (_sourceMode == _SavingSourceMode.multi)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in candidates)
                    CheckboxListTile(
                      key: ValueKey('plan-editor-source-${item.node.id}'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(item.node.title),
                      subtitle: Text(
                        '可占用 ¥ ${Money(item.consumableCents)}',
                      ),
                      value: _sourceMultiIds.contains(item.node.id),
                      onChanged: (checked) => setState(() {
                        if (checked == true) {
                          _sourceMultiIds.add(item.node.id);
                        } else {
                          _sourceMultiIds.remove(item.node.id);
                        }
                      }),
                    ),
                ],
              ),
            if (_sourceMode != _SavingSourceMode.none &&
                monthly > 0 &&
                candidates.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _sourcePlanText(selected),
                key: const ValueKey('plan-editor-source-preview'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (_sourceMode == _SavingSourceMode.single &&
                  singleConsumable < monthly) ...[
                const SizedBox(height: 4),
                Text(
                  '这个计划还能占用 ¥ ${Money(singleConsumable)}，'
                  '不足每月 ¥ ${Money(monthly)}。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ] else if (allocated < monthly) ...[
                const SizedBox(height: 4),
                Text(
                  '选中的计划合计只能占用 ¥ ${Money(allocated)}，'
                  '还差 ¥ ${Money(monthly - allocated)} 没有来源。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  String _sourcePlanText(Map<String, int> selected) {
    if (selected.isEmpty) {
      return _sourceMode == _SavingSourceMode.single
          ? '先选一个来源计划。'
          : '先勾选要调整预算的计划。';
    }
    final titles = {
      for (final node in widget.session.planBudgetView.nodes)
        node.id: node.title,
    };
    final parts = [
      for (final entry in selected.entries)
        '「${titles[entry.key] ?? '计划'}」¥ ${Money(entry.value)}',
    ];
    return '每月从 ${parts.join('、')} 的预算里占用。';
  }
}

/// 一个日历里选完整时间段：只显示开始日和结束日，点开是一个日历选择范围。
final class _PlanRangeField extends StatelessWidget {
  const _PlanRangeField({
    required this.fieldKey,
    required this.start,
    required this.end,
    required this.onTap,
  });

  final Key fieldKey;
  final DateTime start;
  final DateTime end;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: fieldKey,
      borderRadius: context.ledgerShapes.circular(12),
      onTap: onTap,
      child: InputDecorator(
        decoration: const InputDecoration(
          suffixIcon: Icon(Icons.date_range_outlined),
        ),
        child: Text('${_dateText(start)} 至 ${_dateText(end)}'),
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请填写名称和大于 0 的金额')));
      return;
    }
    if (parsedDate == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请选择有效日期')));
      return;
    }
    _date = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);
    if (_date.isBefore(widget.startAt) || _date.isAfter(widget.endAt)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('日期要落在计划时间范围内')));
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