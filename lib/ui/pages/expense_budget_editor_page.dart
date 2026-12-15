// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/rules/report.dart';
import '../adapters/expense_budget_plan_adapter.dart';
import '../theme/page_themes.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';

final class BudgetItemDraft {
  const BudgetItemDraft({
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

/// 支出预算的创建与编辑。
///
/// 静态预算先定总额再拆分；动态预算先列事项再反推总额。两者最终都是同一棵
/// 计划预算树，只是根节点金额由谁先确定。
final class ExpenseBudgetEditorPage extends StatefulWidget {
  const ExpenseBudgetEditorPage({
    super.key,
    required this.session,
    required this.initialPeriod,
    this.nodeId,
    this.onChanged,
  });

  final LedgerSession session;
  final ReportPeriod initialPeriod;
  final String? nodeId;
  final VoidCallback? onChanged;

  @override
  State<ExpenseBudgetEditorPage> createState() =>
      _ExpenseBudgetEditorPageState();
}

class _ExpenseBudgetEditorPageState extends State<ExpenseBudgetEditorPage> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  late final TextEditingController _startController;
  late final TextEditingController _endController;
  late DateTime _start;
  late DateTime _end;
  bool _dynamic = false;
  bool _dailyPacingEnabled = true;
  bool _createCompanion = false;
  bool _busy = false;
  String? _categoryId;
  final List<BudgetItemDraft> _items = [];

  PlanBudgetNode? get _root => widget.nodeId == null
      ? null
      : widget.session.planBudgetView.byId(widget.nodeId!);

  bool get _editing => widget.nodeId != null;

  DateTime get _today {
    final now = widget.session.now;
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    final periodStart = widget.initialPeriod.start;
    _start = DateTime(periodStart.year, periodStart.month, 1);
    _end = DateTime(_start.year, _start.month + 1, 0);
    final root = _root;
    if (root != null) {
      _start = root.period.start;
      _end = root.period.end;
      _titleController.text = root.title;
      _amountController.text = Money(root.amountCents).toString();
      final policy = widget.session.planSemantics.of(root.id);
      _dailyPacingEnabled = policy?.dailyPacingEnabled ?? true;
      _categoryId = policy?.categoryId;
      final children = widget.session.planBudgetView
          .childrenOf(root.id)
          .where(
            (child) =>
                widget.session.planSemantics.of(child.id)?.usage ==
                PlanUsage.activity,
          )
          .toList();
      _items.addAll([
        for (final child in children)
          BudgetItemDraft(
            nodeId: child.id,
            title: child.title,
            amountCents: child.amountCents,
            date: child.period.start,
          ),
      ]);
      _dynamic =
          children.isNotEmpty && (root.ownAmountCents ?? root.amountCents) == 0;
    }
    _startController = TextEditingController(text: _dateText(_start));
    _endController = TextEditingController(text: _dateText(_end));
    if (!_editing) {
      _titleController.text = '${_start.month} 月支出预算';
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  int get _itemTotalCents =>
      _items.fold(0, (sum, item) => sum + item.amountCents);

  int? get _staticTotalCents {
    final money = Money.tryParse(_amountController.text);
    return money != null && money.cents > 0 ? money.cents : null;
  }

  int get _totalCents => _dynamic ? _itemTotalCents : (_staticTotalCents ?? 0);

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
      helpText: '选择预算开始日',
    );
    if (picked == null) return;
    setState(() {
      _start = DateTime(picked.year, picked.month, picked.day);
      _startController.text = _dateText(_start);
      if (_end.isBefore(_start)) {
        _end = DateTime(_start.year, _start.month + 1, 0);
        _endController.text = _dateText(_end);
      }
    });
  }

  Future<void> _pickEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _end.isBefore(_start) ? _start : _end,
      firstDate: _start,
      lastDate: DateTime(2100),
      helpText: '选择预算结束日',
    );
    if (picked == null) return;
    setState(() {
      _end = DateTime(picked.year, picked.month, picked.day);
      _endController.text = _dateText(_end);
    });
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
    if (!_dynamic) {
      _amountController.text = Money(root.amountCents).toString();
    }
    for (final child in widget.session.planBudgetView.childrenOf(root.id)) {
      if (widget.session.planSemantics.of(child.id)?.usage !=
          PlanUsage.activity) {
        continue;
      }
      _items.add(
        BudgetItemDraft(
          nodeId: child.id,
          title: child.title,
          amountCents: child.amountCents,
          date: child.period.start,
        ),
      );
    }
  }

  Future<void> _addItem() async {
    final result = await showDialog<BudgetItemDraft>(
      context: context,
      builder: (_) => _BudgetItemDialog(
        title: '添加预算明细',
        initialDate: _start.isBefore(_today) ? _today : _start,
        minDate: _start,
        maxDate: _end,
      ),
    );
    if (result == null) return;
    if (_editing) {
      final root = _root;
      if (root == null) return;
      await _run(() async {
        await addExpenseBudgetItem(
          session: widget.session,
          parentId: root.id,
          item: ExpenseBudgetItemInput(
            title: result.title,
            amountCents: result.amountCents,
            date: result.date,
          ),
          categoryId: _categoryId,
        );
        _reloadItems();
      });
    } else {
      setState(() => _items.add(result));
    }
  }

  Future<void> _editItem(int index) async {
    final current = _items[index];
    final result = await showDialog<BudgetItemDraft>(
      context: context,
      builder: (_) => _BudgetItemDialog(
        title: '编辑预算明细',
        initialTitle: current.title,
        initialAmountCents: current.amountCents,
        initialDate: current.date,
        minDate: _start,
        maxDate: _end,
      ),
    );
    if (result == null) return;
    if (!_editing) {
      setState(() => _items[index] = result);
      return;
    }
    final nodeId = current.nodeId;
    if (nodeId == null) return;
    await _run(() async {
      final node = widget.session.planBudgetView.byId(nodeId);
      if (node == null) throw ArgumentError('预算明细不存在');
      await reviseExpenseBudgetItem(
        session: widget.session,
        nodeId: nodeId,
        item: ExpenseBudgetItemInput(
          title: result.title,
          amountCents: result.amountCents,
          date: result.date,
        ),
        categoryId: _categoryId,
      );
      _reloadItems();
    });
  }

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
    if (_editing) {
      await _saveHeader();
    } else {
      await _create();
    }
  }

  Future<void> _create() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _error('请填写预算名称');
      return;
    }
    if (_end.isBefore(_start)) {
      _error('预算结束日不能早于开始日');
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
    if (!_dynamic && _itemTotalCents > total) {
      _error('明细合计不能超过预算总额');
      return;
    }
    if (_createCompanion && !_start.isAfter(_today)) {
      _error('预算开始日要在今天之后，才能创建伴生攒钱计划');
      return;
    }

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

  Future<void> _saveHeader() async {
    final root = _root;
    if (root == null) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _error('请填写预算名称');
      return;
    }
    if (_end.isBefore(_start)) {
      _error('预算结束日不能早于开始日');
      return;
    }
    final total = _dynamic ? _itemTotalCents : _totalCents;
    if (total <= 0) {
      _error('预算金额必须大于 0');
      return;
    }
    if (!_dynamic && _itemTotalCents > total) {
      _error('明细合计不能超过预算总额');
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

  Future<void> _deleteBudget() async {
    final root = _root;
    if (root == null) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('删除这个预算？'),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('预算和它的明细会一起关闭；已经发生的流水不会变化。'),
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      await deleteExpenseBudgetTree(session: widget.session, nodeId: root.id);
      if (mounted) Navigator.of(context).pop(true);
    });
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

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final companion = _companionNode;
    final category = _categoryId == null
        ? '未分类'
        : widget.session.view.categories.pathOf(_categoryId) ?? '未分类';
    return Scaffold(
      appBar: LedgerAppBar(
        title: Text(_editing ? '编辑支出预算' : '新建支出预算'),
        actions: [
          TextButton(
            key: const ValueKey('expense-budget-save'),
            onPressed: _busy ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('expense-budget-title'),
                    controller: _titleController,
                    decoration: const InputDecoration(labelText: '预算名称'),
                  ),
                  const SizedBox(height: 12),
                  LedgerSegmentedButton<bool>(
                    controlKey: const ValueKey('expense-budget-mode'),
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
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('expense-budget-start'),
                          controller: _startController,
                          readOnly: true,
                          onTap: _pickStart,
                          decoration: const InputDecoration(
                            labelText: '开始日',
                            suffixIcon: Icon(Icons.calendar_today_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('expense-budget-end'),
                          controller: _endController,
                          readOnly: true,
                          onTap: _pickEnd,
                          decoration: const InputDecoration(
                            labelText: '结束日',
                            suffixIcon: Icon(Icons.calendar_today_outlined),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (!_dynamic)
                    TextField(
                      key: const ValueKey('expense-budget-amount'),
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
                      label: '明细合计',
                      value: '¥ ${Money(_itemTotalCents)}',
                    ),
                  const SizedBox(height: 8),
                  LedgerSwitchListTile(
                    key: const ValueKey('expense-budget-pacing'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('动态显示今日可用'),
                    subtitle: const Text('按剩余额度和剩余天数重算，不改变预算总额'),
                    value: _dailyPacingEnabled,
                    onChanged: (value) =>
                        setState(() => _dailyPacingEnabled = value),
                  ),
                  ListTile(
                    key: const ValueKey('expense-budget-category'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('类目'),
                    subtitle: Text(category),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _pickCategory,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: Text('预算明细', style: theme.textTheme.titleMedium)),
              TextButton.icon(
                key: const ValueKey('expense-budget-add-item'),
                onPressed: _busy ? null : _addItem,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加事项'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_items.isEmpty)
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _dynamic
                      ? '还没有明细。动态预算至少要添加一笔待支出事项。'
                      : '还没有明细。可以只设一个总额，也可以把它拆成具体事项。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            )
          else
            LedgerGlassCard(
              child: Column(
                children: [
                  for (final (index, item) in _items.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    ListTile(
                      key: ValueKey('expense-budget-item-$index'),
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
                            onPressed: _busy ? null : () => _removeItem(index),
                            icon: const Icon(Icons.delete_outline, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_editing) ...[
            const SizedBox(height: 16),
            LedgerGlassCard(
              child: ListTile(
                key: const ValueKey('expense-budget-companion'),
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
            const SizedBox(height: 24),
            OutlinedButton.icon(
              key: const ValueKey('expense-budget-delete'),
              onPressed: _busy ? null : _deleteBudget,
              icon: const Icon(Icons.delete_outline),
              label: const Text('删除预算'),
            ),
          ] else if (_start.isAfter(_today)) ...[
            const SizedBox(height: 16),
            LedgerGlassCard(
              child: LedgerSwitchListTile(
                key: const ValueKey('expense-budget-create-companion'),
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

class _BudgetItemDialog extends StatefulWidget {
  const _BudgetItemDialog({
    required this.title,
    required this.initialDate,
    required this.minDate,
    required this.maxDate,
    this.initialTitle,
    this.initialAmountCents,
  });

  final String title;
  final DateTime initialDate;
  final DateTime minDate;
  final DateTime maxDate;
  final String? initialTitle;
  final int? initialAmountCents;

  @override
  State<_BudgetItemDialog> createState() => _BudgetItemDialogState();
}

class _BudgetItemDialogState extends State<_BudgetItemDialog> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.initialTitle,
  );
  late final TextEditingController _amountController = TextEditingController(
    text: widget.initialAmountCents == null
        ? ''
        : Money(widget.initialAmountCents!).toString(),
  );
  late final TextEditingController _dateController = TextEditingController(
    text: _dateText(widget.initialDate),
  );
  late DateTime _date = widget.initialDate;

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: widget.minDate,
      lastDate: widget.maxDate,
      helpText: '选择事项日期',
    );
    if (picked == null) return;
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
      _dateController.text = _dateText(_date);
    });
  }

  void _submit() {
    final title = _titleController.text.trim();
    final money = Money.tryParse(_amountController.text);
    if (title.isEmpty || money == null || money.cents <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请填写名称和大于 0 的金额')));
      return;
    }
    Navigator.of(
      context,
    ).pop(BudgetItemDraft(title: title, amountCents: money.cents, date: _date));
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: Text(widget.title),
      confirmLabel: '保存',
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('budget-item-title'),
            controller: _titleController,
            decoration: const InputDecoration(labelText: '事项名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('budget-item-amount'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '金额',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('budget-item-date'),
            controller: _dateController,
            readOnly: true,
            onTap: _pickDate,
            decoration: const InputDecoration(
              labelText: '日期',
              suffixIcon: Icon(Icons.calendar_today_outlined),
            ),
          ),
        ],
      ),
    );
  }
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
