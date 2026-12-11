// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import 'category_picker_sheet.dart';

final class PlanningEntryInput {
  const PlanningEntryInput({
    required this.kind,
    required this.title,
    required this.amountCents,
    required this.firstDueAt,
    required this.repeat,
    required this.recurrence,
    this.endDate,
    this.categoryId,
    this.accountId,
    this.fromAccountId,
    this.toAccountId,
    this.advanceId,
  });

  final PlanKind kind;
  final String title;
  final int amountCents;
  final DateTime firstDueAt;
  final bool repeat;
  final RecurrenceSpec recurrence;
  final DateTime? endDate;
  final String? categoryId;

  /// 单账户：支出 / 应付是付款账户，收入 / 应收是到账账户。
  final String? accountId;

  /// 转移的转出与转入账户。
  final String? fromAccountId;
  final String? toAccountId;

  /// 归还挂的欠条。
  final String? advanceId;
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
  PlanKind _kind = PlanKind.expense;
  DateTime _firstDueAt = DateTime.now();
  DateTime? _endDate;
  String? _categoryId;
  String _accountId = _noAccount;
  String _fromAccountId = _noAccount;
  String _toAccountId = _noAccount;
  String? _advanceId;
  bool _repeat = false;
  int _repeatIndex = 1;

  bool get _isIncomeExpense =>
      _kind == PlanKind.expense || _kind == PlanKind.income;
  bool get _isTransfer => _kind == PlanKind.transfer;
  bool get _isRepay => _kind.isAdvance;

  /// 归还可以挂的欠条：对外待收（垫付、借出）与应付（别人借给我），
  /// 未结清、未取消。账户间欠条用资金转移补回，不在这里。
  List<Borrow> get _repayableBorrows => [
    for (final borrow in widget.view.borrows)
      if (!borrow.cancelled &&
          !borrow.isSettled &&
          (borrow.isPayable || borrow.isExternalReceivable))
        borrow,
  ];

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

  void _setKind(PlanKind kind) {
    setState(() {
      _kind = kind;
      if (!_isIncomeExpense) _categoryId = null;
      if (_isTransfer) _accountId = _noAccount;
      if (!_isTransfer) {
        _fromAccountId = _noAccount;
        _toAccountId = _noAccount;
      }
      if (!_isRepay) _advanceId = null;
    });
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
    final kind = _kind == PlanKind.income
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

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;
    final advance = _isRepay
        ? _repayableBorrows.where((item) => item.id == _advanceId).firstOrNull
        : null;
    if (_isRepay && advance == null) return;
    Navigator.of(context).pop(
      PlanningEntryInput(
        kind: switch (_kind) {
          // 归还的方向跟着欠条走：别人借给我的是应付，其余是对外应收。
          PlanKind.receivable || PlanKind.payable =>
            advance!.isPayable ? PlanKind.payable : PlanKind.receivable,
          _ => _kind,
        },
        title: _titleController.text.trim(),
        amountCents: money.cents,
        firstDueAt: _firstDueAt,
        repeat: _repeat,
        recurrence: _repeatOptions[_repeatIndex].recurrence,
        endDate: _repeat ? _endDate : null,
        categoryId: _isIncomeExpense ? _categoryId : null,
        accountId: _isIncomeExpense && _accountId != _noAccount
            ? _accountId
            : null,
        fromAccountId: _isTransfer ? _fromAccountId : null,
        toAccountId: _isTransfer ? _toAccountId : null,
        advanceId: advance?.id,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accounts = widget.view.accounts.where((account) => !account.deleted);
    final categoryLabel = widget.view.categories.pathOf(_categoryId) ?? '未分类';
    final borrows = _repayableBorrows;
    final advanceValid = borrows.any((item) => item.id == _advanceId);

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
                SegmentedButton<PlanKind>(
                  segments: const [
                    ButtonSegment(
                      value: PlanKind.expense,
                      label: Text('支出'),
                      icon: Icon(Icons.arrow_upward),
                    ),
                    ButtonSegment(
                      value: PlanKind.income,
                      label: Text('收入'),
                      icon: Icon(Icons.arrow_downward),
                    ),
                    ButtonSegment(
                      value: PlanKind.transfer,
                      label: Text('转移'),
                      icon: Icon(Icons.swap_horiz),
                    ),
                    ButtonSegment(
                      value: PlanKind.receivable,
                      label: Text('归还'),
                      icon: Icon(Icons.handshake_outlined),
                    ),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (values) => _setKind(values.single),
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
                  decoration: InputDecoration(
                    labelText: '金额',
                    prefixText: '¥ ',
                    helperText: _isRepay ? '归还不进收支，只冲减欠条' : null,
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
                if (_isRepay) ...[
                  DropdownButtonFormField<String>(
                    key: const ValueKey('planning-advance'),
                    initialValue: advanceValid ? _advanceId : null,
                    decoration: const InputDecoration(
                      labelText: '欠条',
                      hintText: '选择要归还的欠条',
                    ),
                    items: [
                      for (final borrow in borrows)
                        DropdownMenuItem(
                          value: borrow.id,
                          child: Text(
                            '${_borrowLabel(borrow)} · '
                            '未结 ¥ ${Money(borrow.outstandingCents)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _advanceId = value ?? _advanceId),
                    validator: (value) =>
                        value == null || value.isEmpty ? '请选择欠条' : null,
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  key: const ValueKey('planning-date'),
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(_dateText(_firstDueAt)),
                ),
                const SizedBox(height: 8),
                if (_isTransfer) ...[
                  DropdownButtonFormField<String>(
                    key: const ValueKey('planning-from-account'),
                    initialValue: _fromAccountId,
                    decoration: const InputDecoration(labelText: '转出账户'),
                    items: [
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
                        setState(() => _fromAccountId = value ?? _noAccount),
                    validator: (value) =>
                        value == null || value == _noAccount ? '请选择转出账户' : null,
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('planning-to-account'),
                    initialValue: _toAccountId,
                    decoration: const InputDecoration(labelText: '转入账户'),
                    items: [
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
                        setState(() => _toAccountId = value ?? _noAccount),
                    validator: (value) {
                      if (value == null || value == _noAccount) {
                        return '请选择转入账户';
                      }
                      if (value == _fromAccountId) return '转入账户不能与转出相同';
                      return null;
                    },
                  ),
                ] else if (_isIncomeExpense) ...[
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
                ],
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

  String _borrowLabel(Borrow borrow) {
    final name = borrow.isPayable
        ? (borrow.externalParty ?? '应付')
        : (borrow.reason.isNotEmpty ? borrow.reason : '待收');
    return name;
  }
}

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
