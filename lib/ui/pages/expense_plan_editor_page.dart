// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_lifecycle.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../application/usecases/income_leverage.dart';
import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/income_leverage.dart';
import '../../domain/plan_effects.dart';
import '../../domain/rules/report.dart';
import '../adapters/expense_budget_plan_adapter.dart';
import '../adapters/plan_editor_plan_adapter.dart';
import '../adapters/plan_tree_adapter.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import '../../domain/model/page_tool.dart';
import '../adapters/plan_lifecycle_adapter.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/plan_tree_dialogs.dart';
import '../widgets/planning_calendar_card.dart';
import 'plan_node_detail_page.dart';
import 'spending_plan_calculator_page.dart';

/// 支出计划的两种口径，写的是同一棵计划预算树。
///
/// [budget] 是额度预算：先定额度，按剩余额度和剩余天数算今日可用；
/// [goal] 是支出目标：为一件要花的钱定目标金额和截止日，可以提前留存。
enum ExpensePlanMode { budget, goal }

final class ExpensePlanItemDraft {
  const ExpensePlanItemDraft({
    this.nodeId,
    required this.title,
    required this.amountCents,
    required this.date,
  });

  final String? nodeId;
  final String title;
  final int amountCents;
  final DateTime date;
}

/// 支出计划的创建与编辑。
///
/// 新建时按类型进入独立创建页：支出预算只显示预算字段，支出目标只显示
/// 目标字段，不再用分段按钮把两种类型混在一张表里。编辑时类型由现有节点决定。
final class ExpensePlanEditorPage extends StatefulWidget {
  const ExpensePlanEditorPage({
    super.key,
    required this.session,
    required this.initialPeriod,
    this.nodeId,
    this.initialMode,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final String? nodeId;

  /// 新建时的类型；为空时默认支出预算。编辑时以现有节点的语义为准。
  final ExpensePlanMode? initialMode;
  final VoidCallback? onChanged;

  @override
  State<ExpensePlanEditorPage> createState() => _ExpensePlanEditorPageState();
}

class _ExpensePlanEditorPageState extends State<ExpensePlanEditorPage> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _targetController = TextEditingController();
  final _savedController = TextEditingController();
  late final TextEditingController _startController;
  late final TextEditingController _endController;
  late DateTime _start;

  /// 结束日可以留空：不设结束日表示长期计划；开始日必须有值。
  DateTime? _end;
  ExpensePlanMode _mode = ExpensePlanMode.budget;
  bool _dynamic = false;
  bool _dailyPacingEnabled = true;
  bool _sinkingMode = false;
  bool _createCompanion = false;
  bool _busy = false;
  String? _categoryId;
  final List<ExpensePlanItemDraft> _items = [];

  PlanBudgetNode? get _root => widget.nodeId == null
      ? null
      : widget.session.planBudgetView.byId(widget.nodeId!);

  bool get _editing => widget.nodeId != null;

  DateTime get _today {
    final now = widget.session.now;
    return DateTime(now.year, now.month, now.day);
  }

  /// 参考日历的右端：没有结束日时先看半年，只是展示窗口，不写回计划。
  DateTime get _calendarEnd => _end ?? addClampedMonths(_start, 6);

  @override
  void initState() {
    super.initState();
    final root = _root;
    if (root != null) {
      final policy = widget.session.planSemantics.of(root.id);
      _mode = policy?.usage == PlanUsage.goal
          ? ExpensePlanMode.goal
          : ExpensePlanMode.budget;
      _start = root.period.start;
      _end = root.period.end;
      _titleController.text = root.title;
      // 没有结束日就没有剩余天数，动态今日可用不成立。
      _dailyPacingEnabled =
          (policy?.dailyPacingEnabled ?? true) && root.period.end != null;
      _categoryId = policy?.categoryId;
      _sinkingMode = policy?.sinkingMode ?? false;
      if (_mode == ExpensePlanMode.goal) {
        final target = policy?.goalTargetCents;
        if (target != null && target > 0) {
          _targetController.text = Money(target).toString();
        }
        final saved = widget.session.planSavingLedger.savedCentsOf(root.id);
        if (saved > 0) _savedController.text = Money(saved).toString();
        _reloadItems();
      } else {
        _amountController.text = Money(root.amountCents).toString();
        _reloadItems();
        _dynamic =
            _items.isNotEmpty && (root.ownAmountCents ?? root.amountCents) == 0;
      }
    } else {
      // 新建页按类型进入：预算默认今天开始、到本月底；目标默认半年窗口。
      _mode = widget.initialMode ?? ExpensePlanMode.budget;
      _start = _today;
      _end = _mode == ExpensePlanMode.goal
          ? addClampedMonths(_start, 6)
          : DateTime(_start.year, _start.month + 1, 0);
      _titleController.text = _mode == ExpensePlanMode.goal
          ? '${_start.month} 月支出目标'
          : '${_start.month} 月支出预算';
    }
    _startController = TextEditingController(text: _dateText(_start));
    _endController = TextEditingController(
      text: _end == null ? '' : _dateText(_end!),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _targetController.dispose();
    _savedController.dispose();
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  int get _itemTotalCents =>
      _items.fold(0, (sum, item) => sum + item.amountCents);

  /// 预算根下面的子计划：可以再拆分的计划节点。
  List<PlanBudgetNode> get _subPlans {
    final root = _root;
    if (root == null) return const [];
    return [
      for (final child in widget.session.planBudgetView.childrenOf(root.id))
        if (widget.session.planSemantics.of(child.id)?.usage ==
            PlanUsage.subPlan)
          child,
    ];
  }

  int get _subPlanTotalCents =>
      _subPlans.fold(0, (sum, node) => sum + node.amountCents);

  int? get _staticTotalCents {
    final money = Money.tryParse(_amountController.text);
    return money != null && money.cents > 0 ? money.cents : null;
  }

  /// 动态预算的总额由明细和子计划反推；静态预算的总额由用户填写。
  int get _totalCents => _dynamic
      ? _itemTotalCents + _subPlanTotalCents
      : (_staticTotalCents ?? 0);

  /// 这个计划是否已经封存：封存后仍可查看与编辑，重新启用后才恢复生效。
  bool get _closed {
    final root = _root;
    if (root == null) return false;
    return widget.session
        .planBudgetLifecycleOn(widget.session.now)
        .closedNodeIds
        .contains(root.id);
  }

  int? get _goalTargetCents {
    final money = Money.tryParse(_targetController.text);
    return money != null && money.cents > 0 ? money.cents : null;
  }

  int get _initialSavedCents {
    final money = Money.tryParse(_savedController.text);
    return money != null && money.cents > 0 ? money.cents : 0;
  }

  /// 支出目标要看的是目标金额；没填目标时，明细合计就是它要花的总额。
  int get _goalNeedCents => _goalTargetCents ?? _itemTotalCents;

  /// 参考收支日历：已有收支加上还没保存的草稿明细，边加边看落在哪一天。
  List<PlanningCalendarEntry> get _calendarEntries {
    final entries = planningCalendarEntriesFromFlows(
      widget.session.planning.flows,
    );
    if (!_editing) {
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

  PlanBudgetNode? get _companionNode {
    final root = _root;
    if (root == null) return null;
    final id = companionSavingNodeId(widget.session, root.id);
    return id == null ? null : widget.session.planBudgetView.byId(id);
  }

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择计划开始日',
    );
    if (picked == null) return;
    setState(() {
      _start = DateTime(picked.year, picked.month, picked.day);
      _startController.text = _dateText(_start);
      final end = _end;
      if (end != null && end.isBefore(_start)) {
        _end = DateTime(_start.year, _start.month + 1, 0);
        _endController.text = _dateText(_end!);
      }
    });
  }

  Future<void> _pickEnd() async {
    final end = _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: end == null || end.isBefore(_start) ? _start : end,
      firstDate: _start,
      lastDate: DateTime(2100),
      helpText: '选择计划结束日',
    );
    if (picked == null) return;
    setState(() {
      _end = DateTime(picked.year, picked.month, picked.day);
      _endController.text = _dateText(_end!);
    });
  }

  /// 清掉结束日 = 不设结束日（长期）。「动态显示今日可用」要按剩余天数算，
  /// 没有结束日就算不出来，所以清掉结束日时顺手把这个功能关掉。
  void _clearEnd() {
    final hadPacing = _dailyPacingEnabled;
    setState(() {
      _end = null;
      _endController.text = '';
      _dailyPacingEnabled = false;
    });
    if (hadPacing) {
      _error('没有结束日时，动态显示今日可用按关闭处理');
    }
  }

  /// 校验只在真正要开启「动态显示今日可用」时做：它要按结束日算剩余天数。
  void _setDailyPacingEnabled(bool value) {
    if (value && _end == null) {
      _error('先设置结束日，才能开启动态显示今日可用');
      return;
    }
    setState(() => _dailyPacingEnabled = value);
  }

  Future<void> _pickCategory() async {
    final choice = await showCategoryPicker(
      context,
      tree: widget.session.view.categories,
      kind: CategoryKind.expense,
      selectedId: _categoryId,
    );
    if (choice == null) return;
    setState(() => _categoryId = choice.clear ? null : choice.id);
  }

  void _reloadItems() {
    final root = _root;
    _items.clear();
    if (root == null) return;
    if (_mode == ExpensePlanMode.budget && !_dynamic) {
      _amountController.text = Money(root.amountCents).toString();
    }
    for (final child in widget.session.planBudgetView.childrenOf(root.id)) {
      if (widget.session.planSemantics.of(child.id)?.usage !=
          PlanUsage.detail) {
        continue;
      }
      _items.add(
        ExpensePlanItemDraft(
          nodeId: child.id,
          title: child.title,
          amountCents: child.amountCents,
          date: child.period.start,
        ),
      );
    }
  }

  Future<void> _addItem() async {
    final result = await showPlanDetailDialog(
      context,
      minDate: _start,
      maxDate: _end,
      accounts: _accounts,
      initialDate: _start.isBefore(_today) ? _today : _start,
      keyPrefix: 'budget-item',
      title: '添加明细',
    );
    if (result == null) return;
    final draft = ExpensePlanItemDraft(
      title: result.title,
      amountCents: result.amountCents,
      date: result.date,
    );
    if (_editing) {
      final root = _root;
      if (root == null) return;
      await _run(() async {
        await addExpenseBudgetItem(
          session: widget.session,
          parentId: root.id,
          item: ExpenseBudgetItemInput(
            title: draft.title,
            amountCents: draft.amountCents,
            date: draft.date,
          ),
          categoryId: _categoryId,
        );
        _reloadItems();
      });
    } else {
      setState(() => _items.add(draft));
    }
  }

  Future<void> _editItem(int index) async {
    final current = _items[index];
    final result = await showPlanDetailDialog(
      context,
      minDate: _start,
      maxDate: _end,
      accounts: _accounts,
      initialDate: current.date,
      keyPrefix: 'budget-item',
      title: '修改明细',
      initialTitle: current.title,
      initialAmountCents: current.amountCents,
    );
    if (result == null) return;
    final draft = ExpensePlanItemDraft(
      nodeId: current.nodeId,
      title: result.title,
      amountCents: result.amountCents,
      date: result.date,
    );
    if (!_editing) {
      setState(() => _items[index] = draft);
      return;
    }
    final nodeId = current.nodeId;
    if (nodeId == null) return;
    await _run(() async {
      final node = widget.session.planBudgetView.byId(nodeId);
      if (node == null) throw ArgumentError('计划明细不存在');
      await reviseExpenseBudgetItem(
        session: widget.session,
        nodeId: nodeId,
        item: ExpenseBudgetItemInput(
          title: draft.title,
          amountCents: draft.amountCents,
          date: draft.date,
        ),
        categoryId: _categoryId,
      );
      _reloadItems();
    });
  }

  /// 新增子计划：把这笔预算拆成几部分，子计划下面还能再挂明细。
  Future<void> _addSubPlan() async {
    final root = _root;
    if (root == null) return;
    final input = await showSubPlanDialog(
      context,
      parentTitle: root.title,
      minDate: root.period.start,
      maxDate: root.period.end,
      accounts: _accounts,
      availableCents: widget.session.planBudgetView.availableAt(root.id),
      today: _today,
      keyPrefix: 'budget-sub-plan',
    );
    if (input == null) return;
    final total = _staticTotalCents;
    if (!_dynamic && total != null) {
      final used = _itemTotalCents + _subPlanTotalCents + input.amountCents;
      if (used > total) {
        _error('明细和子计划合计不能超过预算总额，请先提高预算总额');
        return;
      }
    }
    await _run(() async {
      await addSubPlan(
        session: widget.session,
        parentId: root.id,
        title: input.title,
        amountCents: input.amountCents,
        start: input.start,
        end: input.end,
        preferredAccountId: input.accountId,
      );
    });
  }

  /// 打开子计划：子计划有自己的明细与子计划，可以进去继续拆。
  Future<void> _openSubPlan(String nodeId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PlanNodeDetailPage(
          session: widget.session,
          nodeId: nodeId,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  List<Account> get _accounts =>
      AccountTrackingScope.enabledOf(
        context,
        fallback: widget.session.config.accountTrackingEnabled,
      )
      ? widget.session.view.accounts
            .where((account) => !account.deleted)
            .toList()
      : const [];

  Future<void> _removeItem(int index) async {
    final current = _items[index];
    if (!_editing || current.nodeId == null) {
      setState(() => _items.removeAt(index));
      return;
    }
    await _run(() async {
      await deleteExpenseBudgetItem(
        session: widget.session,
        nodeId: current.nodeId!,
      );
      _reloadItems();
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!_editing) {
      if (_mode == ExpensePlanMode.budget) {
        await _createBudget();
      } else {
        await _createGoal();
      }
      return;
    }
    if (_mode == ExpensePlanMode.budget) {
      await _saveBudgetHeader();
    } else {
      await _saveGoal();
    }
  }

  Future<void> _createBudget() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _error('请填写预算名称');
      return;
    }
    final end = _end;
    if (end != null && end.isBefore(_start)) {
      _error('预算结束日不能早于开始日');
      return;
    }
    if (_dailyPacingEnabled && end == null) {
      _error('开启动态显示今日可用需要设置结束日');
      return;
    }
    if (_dynamic && _items.isEmpty) {
      _error('动态预算至少要有一条明细');
      return;
    }
    final total = _totalCents;
    if (total <= 0) {
      _error('预算金额必须大于 0');
      return;
    }
    if (!_dynamic && _itemTotalCents + _subPlanTotalCents > total) {
      _error('明细和子计划合计不能超过预算总额');
      return;
    }
    if (_createCompanion && !_start.isAfter(_today)) {
      _error('预算开始日要在今天之后，才能创建伴生攒钱计划');
      return;
    }

    if (!await _confirmIncomeLeverage(addedFloorCents: total)) return;
    setState(() => _busy = true);
    try {
      final own = _dynamic ? 0 : total - _itemTotalCents;
      final rootId = await createExpenseBudgetTree(
        session: widget.session,
        title: title,
        period: PlanBudgetPeriod(start: _start, end: _end),
        totalCents: total,
        ownCents: own,
        items: [
          for (final item in _items)
            ExpenseBudgetItemInput(
              title: item.title,
              amountCents: item.amountCents,
              date: item.date,
            ),
        ],
        categoryId: _categoryId,
        dailyPacingEnabled: _dailyPacingEnabled,
      );
      if (_createCompanion) {
        await _createCompanionFor(rootId, title, total);
      }
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createGoal() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _error('请填写计划名称');
      return;
    }
    final end = _end;
    if (end != null && end.isBefore(_start)) {
      _error('结束日不能早于开始日');
      return;
    }
    if (_goalNeedCents <= 0) {
      _error('请填写目标金额，或添加一条支出明细');
      return;
    }
    if (!_sinkingMode && _initialSavedCents > 0) {
      _error('按期直付的计划不记录已预留；请打开提前留存');
      return;
    }

    setState(() => _busy = true);
    try {
      final explicitTarget = _goalTargetCents;
      await createUnifiedGoalFromEditor(
        session: widget.session,
        spec: PlanSpec(
          title: title,
          startAt: _start,
          endAt: _end,
          targetCents:
              explicitTarget ?? (_sinkingMode ? _itemTotalCents : null),
          targetDirection: explicitTarget != null || _sinkingMode
              ? PlanTargetDirection.outflow
              : null,
          sinkingMode: _sinkingMode,
        ),
        items: [
          for (final item in _items)
            PlanGoalItemInput(
              title: item.title,
              amountCents: item.amountCents,
              date: item.date,
            ),
        ],
        initialSavedCents: _sinkingMode ? _initialSavedCents : 0,
      );
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveBudgetHeader() async {
    final root = _root;
    if (root == null) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _error('请填写预算名称');
      return;
    }
    final end = _end;
    if (end != null && end.isBefore(_start)) {
      _error('预算结束日不能早于开始日');
      return;
    }
    if (_dailyPacingEnabled && end == null) {
      _error('开启动态显示今日可用需要设置结束日');
      return;
    }
    final total = _dynamic ? _itemTotalCents : _totalCents;
    if (total <= 0) {
      _error('预算金额必须大于 0');
      return;
    }
    if (!_dynamic && _itemTotalCents + _subPlanTotalCents > total) {
      _error('明细和子计划合计不能超过预算总额');
      return;
    }
    final added = total - root.amountCents;
    if (added > 0 &&
        !await _confirmIncomeLeverage(addedFloorCents: added)) {
      return;
    }
    setState(() => _busy = true);
    try {
      await reviseExpenseBudgetHeader(
        session: widget.session,
        nodeId: root.id,
        title: title,
        amountCents: total,
        period: PlanBudgetPeriod(start: _start, end: _end),
        categoryId: _categoryId,
        dailyPacingEnabled: _dailyPacingEnabled,
      );
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveGoal() async {
    final root = _root;
    if (root == null) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _error('请填写计划名称');
      return;
    }
    final end = _end;
    if (end != null && end.isBefore(_start)) {
      _error('结束日不能早于开始日');
      return;
    }
    if (_goalNeedCents <= 0) {
      _error('请填写目标金额，或添加一条支出明细');
      return;
    }
    setState(() => _busy = true);
    try {
      await reviseExpenseGoalFromEditor(
        session: widget.session,
        nodeId: root.id,
        title: title,
        period: PlanBudgetPeriod(start: _start, end: _end),
        targetCents: _goalTargetCents,
        sinkingMode: _sinkingMode,
      );
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createCompanionFor(
    String budgetId,
    String title,
    int amountCents,
  ) async {
    final end = DateTime(_start.year, _start.month, _start.day - 1);
    if (end.isBefore(_today)) return;
    await createCompanionSavingPlan(
      session: widget.session,
      budgetId: budgetId,
      title: '$title·攒钱',
      amountCents: amountCents,
      start: _today,
      end: end,
    );
  }

  Future<void> _deletePlan() async {
    final root = _root;
    if (root == null) return;
    final budget = _mode == ExpensePlanMode.budget;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text(budget ? '删除这个预算？' : '删除这个计划？'),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: Text(
          budget
              ? '预算连同子计划与明细会从列表移除；已经发生的流水不会变化。'
              : '计划连同子计划与明细会从列表移除；已经发生的流水不会变化。',
        ),
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      if (budget) {
        await deleteExpenseBudgetTree(session: widget.session, nodeId: root.id);
      } else {
        await PlanLifecycleUseCase(session: widget.session).delete(root.id);
      }
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  /// 重新启用已封存的计划：节点与子树恢复为仍在形成计划。
  Future<void> _reopenPlan() async {
    final root = _root;
    if (root == null) return;
    await _run(() => reopenPlanNode(session: widget.session, nodeId: root.id));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      widget.onChanged?.call();
      if (mounted) setState(() {});
    } catch (error) {
      _error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 支出预算保存前的收入负债比闸门：超限时二次确认，或从其他支出预算 / 支出计划调拨。
  Future<bool> _confirmIncomeLeverage({required int addedFloorCents}) async {
    if (addedFloorCents <= 0) return true;
    var check = checkBudgetIncomeLeverage(
      session: widget.session,
      addedFloorCents: addedFloorCents,
    );
    while (check.exceeded) {
      final decision = await showLedgerDialog<_LeverageDecision>(
        context: context,
        builder: (_) => _IncomeLeverageDialog(check: check),
      );
      if (decision == null || decision == _LeverageDecision.cancel) {
        return false;
      }
      if (decision == _LeverageDecision.confirm) return true;
      if (!await _rebalanceBudget(check)) return false;
      check = checkBudgetIncomeLeverage(
        session: widget.session,
        addedFloorCents: addedFloorCents,
      );
    }
    return true;
  }

  /// 从其他支出预算 / 支出计划调拨：等额调减对方的预算额度。
  Future<bool> _rebalanceBudget(IncomeLeverageCheck check) async {
    final sources = _rebalanceSources();
    if (sources.isEmpty) {
      _error('没有可以调拨的其他支出预算或支出计划');
      return false;
    }
    final pick = await showLedgerDialog<_RebalancePick>(
      context: context,
      builder: (_) => _BudgetRebalanceDialog(
        sources: sources,
        needCents: check.overLimitCents,
      ),
    );
    if (pick == null) return false;
    final session = widget.session;
    final tree = session.planBudgetView;
    final node = tree.byId(pick.nodeId);
    if (node == null) return false;
    final newAmount = node.amountCents - pick.cents;
    if (newAmount <= 0) {
      _error('调拨金额不能超过该预算的总额');
      return false;
    }
    final own = tree.ownAmountAt(node.id);
    final policy = session.planSemantics.of(node.id);
    try {
      await PlanBudgetUseCase(session: session).revise(
        RevisePlanBudget(
          nodeId: node.id,
          title: node.title,
          amountCents: newAmount,
          ownAmountCents: own > newAmount ? newAmount : own,
          period: node.period,
          projection: node.projection,
          effectiveOn: _today,
        ),
      );
      if (policy != null &&
          policy.usage == PlanUsage.goal &&
          policy.goalTargetCents != null) {
        await PlanSemanticsUseCase(session: session).configure(
          ConfigurePlanSemantics(
            nodeId: node.id,
            commitment: policy.commitment,
            categoryId: policy.categoryId,
            counterpartyId: policy.counterpartyId,
            preferredAccountId: policy.preferredAccountId,
            rolloverPolicy: policy.rolloverPolicy,
            dailyPacingEnabled: policy.dailyPacingEnabled,
            dailyPaceCents: policy.dailyPaceCents,
            usage: policy.usage,
            timingCertainty: policy.timingCertainty,
            windowDays: policy.windowDays,
            sinkingMode: policy.sinkingMode,
            periodicSaveCents: policy.periodicSaveCents,
            fundedByBudgetId: policy.fundedByBudgetId,
            priority: policy.priority,
            collect: policy.collect,
            collectCategoryId: policy.collectCategoryId,
            initialSavedCents: policy.initialSavedCents,
            goalTargetCents: newAmount,
            sourceTxnId: policy.sourceTxnId,
            servesBudgetId: policy.servesBudgetId,
            savingPlan: policy.savingPlan,
          ),
        );
      }
    } catch (error) {
      _error('调拨失败：$error');
      return false;
    }
    widget.onChanged?.call();
    if (mounted) setState(() {});
    return true;
  }

  /// 可让出额度的其他支出预算 / 支出计划。
  List<_RebalanceSource> _rebalanceSources() {
    final session = widget.session;
    final tree = session.planBudgetView;
    final closed = session.planBudgetLifecycleOn(session.now).closedNodeIds;
    final envelopes = {
      for (final envelope in session.budgetNow.envelopes)
        envelope.planId: envelope,
    };
    final sources = <_RebalanceSource>[];
    for (final node in tree.nodes) {
      if (node.parentId != null) continue;
      if (node.direction != PlanBudgetDirection.outflow) continue;
      if (node.id == widget.nodeId) continue;
      if (closed.contains(node.id)) continue;
      final usage =
          session.planSemantics.of(node.id)?.usage ?? PlanUsage.budget;
      if (usage != PlanUsage.budget && usage != PlanUsage.goal) continue;
      var reducible = node.amountCents - tree.allocatedByParent(node.id);
      final envelope = envelopes[node.id];
      if (envelope != null) {
        final left =
            envelope.spendableCents -
            envelope.actualCents -
            envelope.committedCents -
            envelope.forecastCents;
        if (left < reducible) reducible = left;
      }
      if (reducible <= 0) continue;
      sources.add(
        _RebalanceSource(
          nodeId: node.id,
          title: node.title,
          reducibleCents: reducible,
        ),
      );
    }
    sources.sort((a, b) => b.reducibleCents.compareTo(a.reducibleCents));
    return sources;
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 参考支出规划计算器：按现在的资金算这笔最多能给多少额度，可一键回填。
  Future<void> _openCalculator() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SpendingPlanCalculatorPage(
          session: widget.session,
          initialPlanId: widget.nodeId,
          rangeStart: widget.initialPeriod.start,
          rangeEnd: widget.initialPeriod.end,
          onApplyAmount: _applyCalculatedAmount,
        ),
      ),
    );
  }

  /// 把计算器算出的额度回填到表单，不写账本；保存仍由用户点保存。
  void _applyCalculatedAmount(int cents) {
    if (!mounted) return;
    final text = Money(cents).toString();
    setState(() {
      if (_mode == ExpensePlanMode.goal) {
        _targetController.text = text;
      } else {
        _dynamic = false;
        _amountController.text = text;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final budget = _mode == ExpensePlanMode.budget;
    final companion = _companionNode;
    final category = _categoryId == null
        ? '未分类'
        : widget.session.view.categories.pathOf(_categoryId) ?? '未分类';
    final pageTitle = _editing
        ? (budget ? '编辑支出预算' : '编辑支出目标')
        : (budget ? '新建支出预算' : '新建支出目标');
    return LedgerPageShell(
      title: pageTitle,
      toolbar: PageToolbar(
        id: 'expense-plan-toolbar',
        pinned: const [PageTool.save],
        separatePills: true,
        itemKeys: const {PageTool.save: ValueKey('expense-plan-save')},
        disabledItems: _busy ? const {PageTool.save} : const {},
        onAction: (_) => _save(),
        menuActions: [
          PageToolMenuItem(
            key: const ValueKey('expense-plan-add-item'),
            label: '添加明细',
            icon: Icons.playlist_add_rounded,
            enabled: !_busy,
            onTap: _addItem,
          ),
          if (budget && _editing)
            PageToolMenuItem(
              key: const ValueKey('expense-plan-add-sub-plan'),
              label: '新增子计划',
              icon: Icons.account_tree_outlined,
              enabled: !_busy,
              onTap: _addSubPlan,
            ),
          if (_closed)
            PageToolMenuItem(
              key: const ValueKey('expense-plan-reopen'),
              label: '重新启用',
              icon: Icons.restore_rounded,
              enabled: !_busy,
              onTap: _reopenPlan,
            ),
          if (_editing)
            PageToolMenuItem(
              key: const ValueKey('expense-plan-delete'),
              label: budget ? '删除预算' : '删除计划',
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
          if (_closed) ...[
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '已封存：保存不会重新启用；需要恢复请在右上角「更多操作」里重新启用。',
                  key: const ValueKey('expense-plan-closed-hint'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    budget
                        ? '定额度，按剩余额度和剩余天数算出今日还能花多少。'
                        : '为一件要花的钱定目标金额和截止日，可以提前留存。',
                    key: const ValueKey('expense-plan-type-hint'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('expense-plan-title'),
                    controller: _titleController,
                    decoration: InputDecoration(
                      labelText: budget ? '预算名称' : '计划名称',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('expense-plan-start'),
                          controller: _startController,
                          readOnly: true,
                          onTap: _pickStart,
                          decoration: const InputDecoration(
                            labelText: '开始日',
                            suffixIcon: Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                            suffixIconConstraints: BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('expense-plan-end'),
                          controller: _endController,
                          readOnly: true,
                          onTap: _pickEnd,
                          decoration: InputDecoration(
                            labelText: '结束日',
                            hintText: '不设结束日',
                            suffixIcon: _end == null
                                ? const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 18,
                                  )
                                : IconButton(
                                    key: const ValueKey(
                                      'expense-plan-end-clear',
                                    ),
                                    tooltip: '清除结束日',
                                    onPressed: _clearEnd,
                                    icon: const Icon(Icons.close, size: 18),
                                  ),
                            suffixIconConstraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('expense-plan-calculator'),
                      onPressed: _openCalculator,
                      icon: const Icon(Icons.calculate_outlined, size: 18),
                      label: const Text('算一下能花多少'),
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (budget) ...[
                    LedgerSegmentedButton<bool>(
                      controlKey: const ValueKey('expense-plan-mode'),
                      segments: const [
                        ButtonSegment(value: false, label: Text('静态预算')),
                        ButtonSegment(value: true, label: Text('动态预算')),
                      ],
                      selected: {_dynamic},
                      onSelectionChanged: (value) {
                        setState(() => _dynamic = value.first);
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _dynamic ? '先列明事项，合计就是预算总额。' : '先定预算总额，再把额度分给明细。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!_dynamic)
                      TextField(
                        key: const ValueKey('expense-plan-amount'),
                        controller: _amountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '预算总额',
                          prefixText: '¥ ',
                        ),
                        onChanged: (_) => setState(() {}),
                      )
                    else
                      _ReadonlyMetric(
                        label: '明细与子计划合计',
                        value:
                            '¥ ${Money(_itemTotalCents + _subPlanTotalCents)}',
                      ),
                    const SizedBox(height: 8),
                    LedgerSwitchListTile(
                      key: const ValueKey('expense-plan-pacing'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('动态显示今日可用'),
                      subtitle: const Text('按剩余额度和剩余天数重算，不改变预算总额'),
                      value: _dailyPacingEnabled,
                      onChanged: _setDailyPacingEnabled,
                    ),
                    ListTile(
                      key: const ValueKey('expense-plan-category'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('类目'),
                      subtitle: Text(category),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _pickCategory,
                    ),
                  ] else ...[
                    TextField(
                      key: const ValueKey('expense-plan-target'),
                      controller: _targetController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: '目标金额（可选）',
                        prefixText: '¥ ',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (_goalTargetCents != null &&
                        _items.isNotEmpty &&
                        _goalTargetCents != _itemTotalCents)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _goalTargetCents! > _itemTotalCents
                              ? '离目标还差 ¥ ${Money(_goalTargetCents! - _itemTotalCents)}'
                              : '明细已超出目标 ¥ ${Money(_itemTotalCents - _goalTargetCents!)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _goalTargetCents! > _itemTotalCents
                                ? theme.colorScheme.onSurfaceVariant
                                : theme.colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    LedgerSwitchListTile(
                      key: const ValueKey('expense-plan-sinking'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('提前从日常预算留存'),
                      subtitle: const Text('在计划用钱前分月准备'),
                      value: _sinkingMode,
                      onChanged: (value) =>
                          setState(() => _sinkingMode = value),
                    ),
                    if (_sinkingMode && !_editing) ...[
                      const SizedBox(height: 8),
                      TextField(
                        key: const ValueKey('expense-plan-initial-saved'),
                        controller: _savedController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '已经预留（可选）',
                          prefixText: '¥ ',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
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
                  Text('明细', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    '从右上角「更多操作」添加明细。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_items.isEmpty)
                    Text(
                      budget
                          ? (_dynamic
                                ? '还没有明细。动态预算至少要有一笔待支出。'
                                : '还没有明细。可以只设一个总额，也可以把它拆成具体事项。')
                          : '还没有明细。可以只填目标金额，也可以列几笔要花的钱。',
                      style: theme.textTheme.bodySmall,
                    )
                  else ...[
                    for (final (index, item) in _items.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      ListTile(
                        key: ValueKey('expense-plan-item-$index'),
                        title: Text(item.title),
                        subtitle: Text(_dateText(item.date)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('¥ ${Money(item.amountCents)}'),
                            IconButton(
                              tooltip: '编辑明细',
                              onPressed: _busy ? null : () => _editItem(index),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                            ),
                            IconButton(
                              tooltip: '删除明细',
                              onPressed: _busy
                                  ? null
                                  : () => _removeItem(index),
                              icon: const Icon(Icons.delete_outline, size: 18),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text('明细合计', style: theme.textTheme.bodyMedium),
                        const Spacer(),
                        Text(
                          '¥ ${Money(_itemTotalCents)}',
                          key: const ValueKey('expense-plan-item-total'),
                          style: theme.textTheme.titleMedium?.copyWith(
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
          ),
          if (!budget) ...[
            const SizedBox(height: 16),
            PlanningCalendarCard(
              period: ReportPeriod(
                unit: ReportPeriodUnit.day,
                start: _start,
                end: DateTime(
                  _calendarEnd.year,
                  _calendarEnd.month,
                  _calendarEnd.day + 1,
                ),
              ),
              entries: _calendarEntries,
              today: widget.session.now,
              title: '参考收支日历',
              caption:
                  '${_end == null ? '${_dateText(_start)} 起（不设结束日）' : '${_dateText(_start)} 至 ${_dateText(_end!)}'}'
                  ' · 草稿明细会立即出现在日历中',
            ),
          ],
          if (budget && _editing) ...[
            const SizedBox(height: 12),
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('子计划', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '从右上角「更多操作」新增子计划。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_subPlans.isEmpty)
                      Text(
                        '子计划把这笔预算拆成几部分，各自结算；子计划下面还能再挂明细。',
                        style: theme.textTheme.bodySmall,
                      )
                    else
                      for (final node in _subPlans) ...[
                        const Divider(height: 1),
                        ListTile(
                          key: ValueKey('expense-plan-sub-plan-${node.id}'),
                          title: Text(node.title),
                          subtitle: Text(
                            node.period.end == null
                                ? '${_dateText(node.period.start)} 起'
                                : '${_dateText(node.period.start)} – '
                                      '${_dateText(node.period.end!)}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('¥ ${Money(node.amountCents)}'),
                              const SizedBox(width: 4),
                              const Icon(Icons.chevron_right, size: 18),
                            ],
                          ),
                          onTap: () => _openSubPlan(node.id),
                        ),
                      ],
                  ],
                ),
              ),
            ),
          ],
          if (budget && _editing) ...[
            const SizedBox(height: 16),
            LedgerGlassCard(
              child: ListTile(
                key: const ValueKey('expense-plan-companion'),
                leading: const Icon(Icons.savings_outlined),
                title: const Text('伴生攒钱计划'),
                subtitle: Text(
                  companion == null
                      ? (_start.isAfter(_today)
                            ? '在预算开始前按月留存'
                            : '预算已经开始，不能再建伴生攒钱计划')
                      : '已创建：${companion.title}',
                ),
                trailing: companion == null
                    ? TextButton(
                        onPressed: _busy || !_start.isAfter(_today)
                            ? null
                            : () => _run(
                                () => _createCompanionFor(
                                  _root!.id,
                                  _root!.title,
                                  _root!.amountCents,
                                ),
                              ),
                        child: const Text('创建'),
                      )
                    : const Icon(Icons.check_circle_outline),
              ),
            ),
          ] else if (budget && _start.isAfter(_today)) ...[
            const SizedBox(height: 16),
            LedgerGlassCard(
              child: LedgerSwitchListTile(
                key: const ValueKey('expense-plan-create-companion'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                title: const Text('同时创建伴生攒钱计划'),
                subtitle: const Text('从今天到预算开始日前，按月准备这笔钱'),
                value: _createCompanion,
                onChanged: (value) => setState(() => _createCompanion = value),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReadonlyMetric extends StatelessWidget {
  const _ReadonlyMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: Text(
        value,
        style: theme.textTheme.titleMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

enum _LeverageDecision { cancel, confirm, rebalance }

final class _RebalanceSource {
  const _RebalanceSource({
    required this.nodeId,
    required this.title,
    required this.reducibleCents,
  });

  final String nodeId;
  final String title;
  final int reducibleCents;
}

final class _RebalancePick {
  const _RebalancePick({required this.nodeId, required this.cents});

  final String nodeId;
  final int cents;
}

/// 超限提示：二次确认，或转去从其他预算调拨。
final class _IncomeLeverageDialog extends StatelessWidget {
  const _IncomeLeverageDialog({required this.check});

  final IncomeLeverageCheck check;

  @override
  Widget build(BuildContext context) {
    final ratio = check.expectedIncomeCents > 0
        ? '${(check.ratio * 100).toStringAsFixed(1)}%'
        : '—';
    return LedgerFormDialog(
      title: const Text('超出收入负债比上限'),
      confirmLabel: '仍然保存',
      confirmKey: const ValueKey('income-leverage-confirm'),
      onConfirm: () => Navigator.of(context).pop(_LeverageDecision.confirm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '这笔预算需要超前 ¥ ${Money(check.gapCents)}，'
            '占预期收入 $ratio，超过上限 ${check.limitPercent}%。',
          ),
          const SizedBox(height: 8),
          Text(
            '未来 12 个月预期收入 ¥ ${Money(check.expectedIncomeCents)}。'
            '可以二次确认后保存，或从其他支出预算 / 支出计划调拨额度。',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('income-leverage-rebalance'),
              onPressed: () =>
                  Navigator.of(context).pop(_LeverageDecision.rebalance),
              child: const Text('调拨预算'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 调拨预算：选一个可让出的支出预算 / 支出计划，填让出的额度。
final class _BudgetRebalanceDialog extends StatefulWidget {
  const _BudgetRebalanceDialog({
    required this.sources,
    required this.needCents,
  });

  final List<_RebalanceSource> sources;
  final int needCents;

  @override
  State<_BudgetRebalanceDialog> createState() => _BudgetRebalanceDialogState();
}

class _BudgetRebalanceDialogState extends State<_BudgetRebalanceDialog> {
  String? _selectedId;
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  _RebalanceSource? get _selected {
    for (final source in widget.sources) {
      if (source.nodeId == _selectedId) return source;
    }
    return null;
  }

  void _select(_RebalanceSource source) {
    final needed = widget.needCents;
    final suggested =
        needed > 0 && needed < source.reducibleCents
            ? needed
            : source.reducibleCents;
    setState(() {
      _selectedId = source.nodeId;
      _controller.text = Money(suggested).toString();
      _error = null;
    });
  }

  void _submit() {
    final source = _selected;
    if (source == null) {
      setState(() => _error = '先选一个调出预算');
      return;
    }
    final money = Money.tryParse(_controller.text);
    if (money == null || money.cents <= 0) {
      setState(() => _error = '请输入有效的调拨金额');
      return;
    }
    if (money.cents > source.reducibleCents) {
      setState(() => _error = '超过该预算可让出的额度');
      return;
    }
    Navigator.of(
      context,
    ).pop(_RebalancePick(nodeId: source.nodeId, cents: money.cents));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerFormDialog(
      title: const Text('从其他预算调拨'),
      confirmLabel: '调拨',
      confirmKey: const ValueKey('income-leverage-rebalance-confirm'),
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '选一个支出预算或支出计划，把它的额度调减给当前预算。'
            '调减后当前预算的负债比回到上限以内才继续保存。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final source in widget.sources)
                  ListTile(
                    key: ValueKey('rebalance-source:${source.nodeId}'),
                    selected: source.nodeId == _selectedId,
                    title: Text(source.title),
                    subtitle: Text(
                      '可让出 ¥ ${Money(source.reducibleCents)}',
                    ),
                    trailing: source.nodeId == _selectedId
                        ? const Icon(Icons.check_circle_outline)
                        : null,
                    onTap: () => _select(source),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('income-leverage-rebalance-amount'),
            controller: _controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '让出金额（元）',
              prefixText: '¥ ',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}
