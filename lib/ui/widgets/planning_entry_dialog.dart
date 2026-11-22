// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import 'category_picker_sheet.dart';

final class PlanningEntryInput {
  const PlanningEntryInput({
    required this.direction,
    required this.title,
    required this.amountCents,
    required this.firstDueAt,
    required this.repeat,
    required this.recurrence,
    this.endDate,
    this.categoryId,
    this.accountId,
  });

  final PlanDirection direction;
  final String title;
  final int amountCents;
  final DateTime firstDueAt;
  final bool repeat;
  final RecurrenceSpec recurrence;
  final DateTime? endDate;
  final String? categoryId;
  final String? accountId;
}

Future<PlanningEntryInput?> showPlanningEntryDialog(
  BuildContext context, {
  required LedgerView view,
  required DateTime now,
}) => showDialog<PlanningEntryInput>(
  context: context,
  builder: (_) => _PlanningEntryDialog(view: view, now: now),
);

class _PlanningEntryDialog extends StatefulWidget {
  const _PlanningEntryDialog({required this.view, required this.now});

  final LedgerView view;
  final DateTime now;

  @override
  State<_PlanningEntryDialog> createState() => _PlanningEntryDialogState();
}

class _PlanningEntryDialogState extends State<_PlanningEntryDialog> {
  static const _noAccount = '__none__';
  static const _repeatOptions = [
    (
      label: '每周',
      recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.week),
    ),
    (
      label: '每月',
      recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
    ),
    (
      label: '每 3 个月',
      recurrence: RecurrenceSpec(interval: 3, unit: RecurrenceUnit.month),
    ),
    (
      label: '每半年',
      recurrence: RecurrenceSpec(interval: 6, unit: RecurrenceUnit.month),
    ),
    (
      label: '每年',
      recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.year),
    ),
  ];

  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  PlanDirection _direction = PlanDirection.outflow;
  DateTime _firstDueAt = DateTime.now();
  DateTime? _endDate;
  String? _categoryId;
  String _accountId = _noAccount;
  bool _repeat = false;
  int _repeatIndex = 1;

  @override
  void initState() {
    super.initState();
    _firstDueAt = DateTime(widget.now.year, widget.now.month, widget.now.day);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _firstDueAt,
      firstDate: DateTime(widget.now.year - 5),
      lastDate: DateTime(widget.now.year + 20),
    );
    if (picked != null) setState(() => _firstDueAt = picked);
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? _firstDueAt,
      firstDate: _firstDueAt,
      lastDate: DateTime(widget.now.year + 30),
    );
    if (picked != null) setState(() => _endDate = picked);
  }

  Future<void> _pickCategory() async {
    final kind = _direction == PlanDirection.inflow
        ? CategoryKind.income
        : CategoryKind.expense;
    final choice = await showCategoryPicker(
      context,
      tree: widget.view.categories,
      kind: kind,
      selectedId: _categoryId,
    );
    if (choice != null) {
      setState(() => _categoryId = choice.clear ? null : choice.id);
    }
  }

  void _setDirection(PlanDirection direction) {
    final category = widget.view.categories.byId(_categoryId);
    final expectedKind = direction == PlanDirection.inflow
        ? CategoryKind.income
        : CategoryKind.expense;
    setState(() {
      _direction = direction;
      if (category != null && category.kind != expectedKind) {
        _categoryId = null;
      }
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;
    Navigator.of(context).pop(
      PlanningEntryInput(
        direction: _direction,
        title: _titleController.text.trim(),
        amountCents: money.cents,
        firstDueAt: _firstDueAt,
        repeat: _repeat,
        recurrence: _repeatOptions[_repeatIndex].recurrence,
        endDate: _repeat ? _endDate : null,
        categoryId: _categoryId,
        accountId: _accountId == _noAccount ? null : _accountId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accounts = widget.view.accounts.where((account) => !account.deleted);
    final categoryLabel = widget.view.categories.pathOf(_categoryId) ?? '未分类';

    return AlertDialog(
      title: const Text('添加未来收支'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<PlanDirection>(
                  segments: const [
                    ButtonSegment(
                      value: PlanDirection.outflow,
                      label: Text('支出'),
                      icon: Icon(Icons.arrow_upward),
                    ),
                    ButtonSegment(
                      value: PlanDirection.inflow,
                      label: Text('收入'),
                      icon: Icon(Icons.arrow_downward),
                    ),
                  ],
                  selected: {_direction},
                  onSelectionChanged: (values) => _setDirection(values.single),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const ValueKey('planning-title'),
                  controller: _titleController,
                  decoration: const InputDecoration(labelText: '名称'),
                  textInputAction: TextInputAction.next,
                  validator: (value) =>
                      value == null || value.trim().isEmpty ? '请输入名称' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('planning-amount'),
                  controller: _amountController,
                  decoration: const InputDecoration(
                    labelText: '金额',
                    prefixText: '¥ ',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (value) {
                    final money = Money.tryParse(value ?? '');
                    return money == null || money.cents <= 0 ? '请输入有效金额' : null;
                  },
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('planning-date'),
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(_dateText(_firstDueAt)),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _accountId,
                  decoration: const InputDecoration(labelText: '账户'),
                  items: [
                    const DropdownMenuItem(
                      value: _noAccount,
                      child: Text('暂不指定'),
                    ),
                    for (final account in accounts)
                      DropdownMenuItem(
                        value: account.id,
                        child: Text(
                          account.displayName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _accountId = value ?? _noAccount),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  key: const ValueKey('planning-category'),
                  onPressed: _pickCategory,
                  icon: const Icon(Icons.category_outlined),
                  label: Text(categoryLabel),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('重复'),
                  value: _repeat,
                  onChanged: (value) => setState(() => _repeat = value),
                ),
                if (_repeat) ...[
                  DropdownButtonFormField<int>(
                    initialValue: _repeatIndex,
                    decoration: const InputDecoration(labelText: '重复频率'),
                    items: [
                      for (var i = 0; i < _repeatOptions.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(_repeatOptions[i].label),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _repeatIndex = value ?? 1),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _pickEndDate,
                    icon: const Icon(Icons.event_busy_outlined),
                    label: Text(
                      _endDate == null ? '重复结束日（可选）' : _dateText(_endDate!),
                    ),
                  ),
                ],
                if (_repeat) ...[
                  const SizedBox(height: 8),
                  Text(
                    '首次发生按上面的日期，之后按本地日历推进。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('planning-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
