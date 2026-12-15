// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/rules/recurrence.dart';
import 'category_picker_sheet.dart';
import 'ledger_controls.dart';
import 'ledger_dropdown.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';
import './ledger_help_tip.dart';

final class PlanningEntryInput {
  const PlanningEntryInput({
    required this.kind,
    required this.title,
    required this.amountCents,
    required this.firstDueAt,
    required this.repeat,
    required this.recurrence,
    this.endDate,
    this.windowDays = 0,
    this.categoryId,
    this.accountId,
    this.fromAccountId,
    this.toAccountId,
    this.advanceId,
    this.principalCents,
    this.committed = false,
  });

  /// 每期本金，仅归还计划；金额减本金是利息。
  final int? principalCents;

  final PlanKind kind;
  final String title;
  final int amountCents;
  final DateTime firstDueAt;
  final bool repeat;
  final RecurrenceSpec recurrence;
  final DateTime? endDate;

  /// 浮动天数：> 0 时时间是一个范围（首日到首日 + N 天）。
  final int windowDays;
  final String? categoryId;

  /// 单账户：支出 / 应付是付款账户，收入 / 应收是到账账户。
  final String? accountId;

  /// 转移的转出与转入账户。
  final String? fromAccountId;
  final String? toAccountId;

  /// 归还挂的欠条。
  final String? advanceId;

  /// 是否已承诺；只用于一次性收支，重复计划恒为已承诺。
  final bool committed;
}

Future<PlanningEntryInput?> showPlanningEntryDialog(
  BuildContext context, {
  required LedgerView view,
  required DateTime now,
  PlanningEntryInput? initial,
  PlanKind? initialKind,
  String? initialAdvanceId,
  String? initialTitle,
  int? initialAmountCents,
  bool initialRepeat = false,
  bool accountTrackingEnabled = true,
}) => showLedgerDialog<PlanningEntryInput>(
  context: context,
  builder: (_) => _PlanningEntryDialog(
    view: view,
    now: now,
    initial: initial,
    initialKind: initialKind,
    initialAdvanceId: initialAdvanceId,
    initialTitle: initialTitle,
    initialAmountCents: initialAmountCents,
    initialRepeat: initialRepeat,
    accountTrackingEnabled: accountTrackingEnabled,
  ),
);

class _PlanningEntryDialog extends StatefulWidget {
  const _PlanningEntryDialog({
    required this.view,
    required this.now,
    this.initial,
    this.initialKind,
    this.initialAdvanceId,
    this.initialTitle,
    this.initialAmountCents,
    this.initialRepeat = false,
    this.accountTrackingEnabled = true,
  });

  final LedgerView view;
  final DateTime now;
  final PlanningEntryInput? initial;
  final PlanKind? initialKind;
  final String? initialAdvanceId;
  final String? initialTitle;
  final int? initialAmountCents;
  final bool initialRepeat;
  final bool accountTrackingEnabled;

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
  final _occurrencesController = TextEditingController();
  PlanKind _kind = PlanKind.expense;
  DateTime _firstDueAt = DateTime.now();
  DateTime? _endDate;
  int _windowDays = 0;
  String? _categoryId;
  String _accountId = _noAccount;
  String _fromAccountId = _noAccount;
  String _toAccountId = _noAccount;
  String? _advanceId;
  final _principalController = TextEditingController();
  bool _repeat = false;

  /// 一次性收支的「已承诺」开关，默认关；重复计划恒为已承诺。
  bool _committed = false;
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
    final initial = widget.initial;
    if (initial != null) {
      _firstDueAt = initial.firstDueAt;
      _titleController.text = initial.title;
      _amountController.text = Money(initial.amountCents).toString();
      _kind = initial.kind;
      _repeat = initial.repeat;
      _endDate = initial.endDate;
      _windowDays = initial.windowDays;
      _categoryId = initial.categoryId;
      _accountId = initial.accountId ?? _noAccount;
      _fromAccountId = initial.fromAccountId ?? _noAccount;
      _toAccountId = initial.toAccountId ?? _noAccount;
      _advanceId = initial.advanceId;
      if (initial.principalCents case final cents?) {
        _principalController.text = Money(cents).toString();
      }
      _committed = initial.committed;
      final frequencyIndex = _repeatOptions.indexWhere(
        (option) =>
            option.recurrence.interval == initial.recurrence.interval &&
            option.recurrence.unit == initial.recurrence.unit,
      );
      if (frequencyIndex >= 0) _repeatIndex = frequencyIndex;
      return;
    }
    final presetTitle = widget.initialTitle?.trim();
    if (presetTitle != null && presetTitle.isNotEmpty) {
      _titleController.text = presetTitle;
    }
    final presetAmount = widget.initialAmountCents;
    if (presetAmount != null && presetAmount > 0) {
      _amountController.text = Money(presetAmount).toString();
    }
    _repeat = widget.initialRepeat;
    final presetAdvanceId = widget.initialAdvanceId;
    if (presetAdvanceId != null) {
      // 归还方向跟着欠条走：别人借给我的是应付，其余是对外应收。
      final borrow = widget.view.borrows
          .where((item) => item.id == presetAdvanceId)
          .firstOrNull;
      if (borrow != null) {
        _kind = borrow.isPayable ? PlanKind.payable : PlanKind.receivable;
        _advanceId = borrow.id;
      }
    } else if (widget.initialKind != null) {
      _kind =
          !widget.accountTrackingEnabled &&
              widget.initialKind == PlanKind.transfer
          ? PlanKind.expense
          : widget.initialKind!;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _occurrencesController.dispose();
    _principalController.dispose();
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

  /// 「共 N 期」换算成结束日：第 N 期就是结束日（endDate 含当天）。
  DateTime? get _effectiveEndDate {
    if (!_repeat) return null;
    final text = _occurrencesController.text.trim();
    if (text.isNotEmpty) {
      final total = int.tryParse(text);
      if (total != null && total >= 1) {
        return occurrenceAt(
          _firstDueAt,
          total - 1,
          _repeatOptions[_repeatIndex].recurrence,
        );
      }
    }
    return _endDate;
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
        endDate: _effectiveEndDate,
        windowDays: _windowDays,
        categoryId: _isIncomeExpense ? _categoryId : null,
        accountId: _isIncomeExpense && _accountId != _noAccount
            ? _accountId
            : null,
        fromAccountId: _isTransfer ? _fromAccountId : null,
        toAccountId: _isTransfer ? _toAccountId : null,
        advanceId: advance?.id,
        principalCents: _principalTextCents,
        committed: !_repeat && _committed,
      ),
    );
  }

  /// 每期本金输入框的金额；不填或无效时为空（整笔都是本金）。
  int? get _principalTextCents {
    if (!_isRepay) return null;
    final text = _principalController.text.trim();
    if (text.isEmpty) return null;
    final money = Money.tryParse(text);
    return money == null || money.cents <= 0 ? null : money.cents;
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.view.accounts.where((account) => !account.deleted);
    final categoryLabel = widget.view.categories.pathOf(_categoryId) ?? '未分类';
    final borrows = _repayableBorrows;
    final advanceValid = borrows.any((item) => item.id == _advanceId);
    final title = widget.initial == null
        ? '添加未来收支'
        : _repeat
        ? '编辑周期计划'
        : '编辑计划收支';

    return LedgerFormDialog(
      title: Text(title),
      confirmLabel: '保存',
      confirmKey: const ValueKey('planning-save'),
      onConfirm: _submit,
      contentWidth: 440,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<PlanKind>(
                segments: [
                  const ButtonSegment(
                    value: PlanKind.expense,
                    label: Text('支出'),
                    icon: Icon(Icons.arrow_upward),
                  ),
                  const ButtonSegment(
                    value: PlanKind.income,
                    label: Text('收入'),
                    icon: Icon(Icons.arrow_downward),
                  ),
                  if (widget.accountTrackingEnabled)
                    const ButtonSegment(
                      value: PlanKind.transfer,
                      label: Text('转移'),
                      icon: Icon(Icons.swap_horiz),
                    ),
                  const ButtonSegment(
                    value: PlanKind.receivable,
                    label: Text('归还'),
                    icon: Icon(Icons.handshake_outlined),
                  ),
                ],
                // 应付与应收共用「归还」一段，实际方向由欠条决定。
                selected: {
                  _kind == PlanKind.payable ? PlanKind.receivable : _kind,
                },
                onSelectionChanged: (values) => _setKind(values.single),
              ),
              const SizedBox(height: 16),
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
                LedgerSelect<String>(
                  controlKey: const ValueKey('planning-advance'),
                  initialValue: advanceValid ? _advanceId : null,
                  decoration: const InputDecoration(
                    labelText: '欠条',
                    hintText: '选择要归还的欠条',
                  ),
                  items: [
                    for (final borrow in borrows)
                      LedgerSelectItem(
                        value: borrow.id,
                        label:
                            '${_borrowLabel(borrow)} · 未结 ¥ ${Money(borrow.outstandingCents)}',
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _advanceId = value ?? _advanceId),
                  validator: (value) =>
                      value == null || value.isEmpty ? '请选择欠条' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('planning-principal'),
                  controller: _principalController,
                  decoration: const InputDecoration(
                    labelText: '每期本金（可选）',
                    hintText: '0.00',
                    suffixIcon: LedgerHelpTip(message: '不填表示整笔都是本金；金额减本金是利息'),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              OutlinedButton.icon(
                key: const ValueKey('planning-date'),
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                  _windowDays == 0
                      ? _dateText(_firstDueAt)
                      : '${_dateText(_firstDueAt)} 起约 $_windowDays 天',
                ),
              ),
              const SizedBox(height: 16),
              LedgerSelect<int>(
                controlKey: const ValueKey('planning-window-days'),
                initialValue: _windowDays,
                decoration: const InputDecoration(labelText: '大约几天（可选）'),
                items: const [
                  LedgerSelectItem(value: 0, label: '就在当天'),
                  LedgerSelectItem(value: 1, label: '起 1 天内'),
                  LedgerSelectItem(value: 2, label: '起 2 天内'),
                  LedgerSelectItem(value: 3, label: '起 3 天内'),
                  LedgerSelectItem(value: 5, label: '起 5 天内'),
                  LedgerSelectItem(value: 7, label: '起 7 天内'),
                ],
                onChanged: (value) => setState(() => _windowDays = value ?? 0),
              ),
              const SizedBox(height: 16),
              if (widget.accountTrackingEnabled && _isTransfer) ...[
                LedgerSelect<String>(
                  controlKey: const ValueKey('planning-from-account'),
                  initialValue: _fromAccountId,
                  decoration: const InputDecoration(labelText: '转出账户'),
                  items: [
                    const LedgerSelectItem(value: _noAccount, label: '暂不指定'),
                    for (final account in accounts)
                      LedgerSelectItem(
                        value: account.id,
                        label: account.displayName,
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _fromAccountId = value ?? _noAccount),
                  validator: (value) =>
                      value == null || value == _noAccount ? '请选择转出账户' : null,
                ),
                const SizedBox(height: 16),
                LedgerSelect<String>(
                  controlKey: const ValueKey('planning-to-account'),
                  initialValue: _toAccountId,
                  decoration: const InputDecoration(labelText: '转入账户'),
                  items: [
                    const LedgerSelectItem(value: _noAccount, label: '暂不指定'),
                    for (final account in accounts)
                      LedgerSelectItem(
                        value: account.id,
                        label: account.displayName,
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
                if (widget.accountTrackingEnabled) ...[
                  LedgerSelect<String>(
                    initialValue: _accountId,
                    decoration: const InputDecoration(labelText: '账户'),
                    items: [
                      const LedgerSelectItem(value: _noAccount, label: '暂不指定'),
                      for (final account in accounts)
                        LedgerSelectItem(
                          value: account.id,
                          label: account.displayName,
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _accountId = value ?? _noAccount),
                  ),
                  const SizedBox(height: 12),
                ],
                OutlinedButton.icon(
                  key: const ValueKey('planning-category'),
                  onPressed: _pickCategory,
                  icon: const Icon(Icons.category_outlined),
                  label: Text(categoryLabel),
                ),
              ],
              const SizedBox(height: 8),
              if (widget.initial == null)
                LedgerSwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('重复'),
                  value: _repeat,
                  onChanged: (value) => setState(() => _repeat = value),
                ),
              if (!_repeat)
                LedgerSwitchListTile(
                  controlKey: const ValueKey('planning-committed'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('已承诺'),
                  subtitle: const Text('已确定的收支；关闭则按可自由裁量参与预测'),
                  value: _committed,
                  onChanged: (value) => setState(() => _committed = value),
                ),
              if (_repeat) ...[
                LedgerSelect<int>(
                  initialValue: _repeatIndex,
                  decoration: const InputDecoration(
                    labelText: '重复频率',
                    suffixIcon: LedgerHelpTip(message: '首次发生按上面的日期，之后按本地日历推进'),
                  ),
                  items: [
                    for (var i = 0; i < _repeatOptions.length; i++)
                      LedgerSelectItem(
                        value: i,
                        label: _repeatOptions[i].label,
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _repeatIndex = value ?? 1),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('planning-occurrences'),
                  controller: _occurrencesController,
                  decoration: const InputDecoration(
                    labelText: '共 N 期（可选）',
                    hintText: '填了以后结束日按期数换算',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(),
                  validator: (value) {
                    final text = value?.trim();
                    if (text == null || text.isEmpty) return null;
                    final total = int.tryParse(text);
                    if (total == null || total < 1) return '请输入期数';
                    return null;
                  },
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _pickEndDate,
                  icon: const Icon(Icons.event_busy_outlined),
                  label: Text(
                    _effectiveEndDate == null
                        ? '重复结束日（可选）'
                        : '重复到 ${_dateText(_effectiveEndDate!)}',
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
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
