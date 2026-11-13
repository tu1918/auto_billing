import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';

/// 手动补记时可选附带的一笔自己账户之间的资金转移。
final class ManualTransferInput {
  const ManualTransferInput({
    required this.fromAccountHint,
    required this.toAccountHint,
    required this.amountCents,
    required this.needsRepay,
  });

  final String fromAccountHint;
  final String toAccountHint;
  final int amountCents;
  final bool needsRepay;
}

/// 手动补记一条流水的输入。金额恒为正数，方向由状态决定。
final class ManualTxnInput {
  const ManualTxnInput({
    required this.accountHint,
    required this.amountCents,
    required this.flow,
    required this.direction,
    required this.occurredAt,
    required this.description,
    this.transfer,
  });

  final String accountHint;
  final int amountCents;
  final FlowKind flow;
  final Direction direction;
  final DateTime occurredAt;
  final String description;

  /// 同一笔操作里附带记录的资金转移。
  final ManualTransferInput? transfer;
}

Future<ManualTxnInput?> showAddTxnDialog(
  BuildContext context, {
  required List<Account> accounts,
  required DateTime now,
}) {
  return showDialog<ManualTxnInput>(
    context: context,
    builder: (_) => _AddTxnDialog(accounts: accounts, now: now),
  );
}

class _AddTxnDialog extends StatefulWidget {
  const _AddTxnDialog({required this.accounts, required this.now});

  final List<Account> accounts;
  final DateTime now;

  @override
  State<_AddTxnDialog> createState() => _AddTxnDialogState();
}

class _AddTxnDialogState extends State<_AddTxnDialog> {
  static const _newAccount = '__new__';

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _accountController = TextEditingController(text: '现金');
  final _transferAmountController = TextEditingController();

  late final List<Account> _accounts = [...widget.accounts]
    ..sort((a, b) => a.displayName.compareTo(b.displayName));
  late final bool _startsWithAccount = _accounts.isNotEmpty;
  late String _accountId = _startsWithAccount
      ? _accounts.first.id
      : _newAccount;
  late DateTime _occurredAt = widget.now;
  FlowKind _flow = FlowKind.expense;
  Direction _direction = Direction.outflow;

  bool _transferOn = false;
  bool _transferNeedsRepay = false;
  late String _transferFromId;
  late String _transferToId;

  bool get _customAccount => _accountId == _newAccount;

  bool get _canTransfer => _accounts.length >= 2;

  @override
  void initState() {
    super.initState();
    if (_accounts.isEmpty) {
      _transferFromId = '';
      _transferToId = '';
    } else {
      // 默认从另一个账户转入当前记账账户，转账方向和付款账户一致。
      _transferToId = _accounts.first.id;
      _transferFromId = _accounts.length >= 2
          ? _accounts[1].id
          : _accounts.first.id;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _accountController.dispose();
    _transferAmountController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(widget.now.year + 1, 12, 31),
      helpText: '选择流水日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _occurredAt.hour,
        _occurredAt.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
      helpText: '选择流水时间',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        _occurredAt.year,
        _occurredAt.month,
        _occurredAt.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  String _accountHintOf(String accountId) => _accounts
      .firstWhere((account) => account.id == accountId)
      .id
      .replaceFirst('acct:', '');

  String _accountNameOf(String accountId) =>
      _accounts.firstWhere((account) => account.id == accountId).displayName;

  void _toggleTransfer(bool value) {
    setState(() {
      _transferOn = value;
      // 常见情形是转移金额就等于这笔流水的金额，先填上，用户仍可修改。
      if (value && _transferAmountController.text.trim().isEmpty) {
        final money = Money.tryParse(_amountController.text);
        if (money != null && money.cents > 0) {
          _transferAmountController.text = Money(money.cents).toString();
        }
      }
    });
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;

    final hint = _customAccount
        ? _accountController.text.trim()
        : _accountHintOf(_accountId);

    ManualTransferInput? transfer;
    if (_transferOn && _canTransfer) {
      final transferMoney = Money.tryParse(_transferAmountController.text);
      if (transferMoney == null || transferMoney.cents <= 0) return;
      transfer = ManualTransferInput(
        fromAccountHint: _accountHintOf(_transferFromId),
        toAccountHint: _accountHintOf(_transferToId),
        amountCents: transferMoney.cents,
        needsRepay: _transferNeedsRepay,
      );
    }

    Navigator.of(context).pop(
      ManualTxnInput(
        accountHint: hint,
        amountCents: money.cents,
        flow: _flow,
        direction: _direction,
        occurredAt: _occurredAt,
        description: _descriptionController.text.trim(),
        transfer: transfer,
      ),
    );
  }

  Widget _repayHint(ThemeData theme) {
    final money = Money.tryParse(_transferAmountController.text);
    if (money == null || money.cents <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '「${_accountNameOf(_transferFromId)}」需要补入 ¥ ${Money(money.cents)}，'
        '「${_accountNameOf(_transferToId)}」需要补出 ¥ ${Money(money.cents)}',
        style: theme.textTheme.bodySmall,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('添加流水'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<FlowKind>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: FlowKind.expense, label: Text('支出')),
                  ButtonSegment(value: FlowKind.income, label: Text('收入')),
                  ButtonSegment(value: FlowKind.excluded, label: Text('不计入')),
                ],
                selected: {_flow},
                onSelectionChanged: (selection) =>
                    setState(() => _flow = selection.first),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amountController,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '金额（元）',
                  hintText: '例如 12.50',
                  prefixText: '¥ ',
                ),
                validator: (value) {
                  final money = Money.tryParse(value ?? '');
                  if (money == null || money.cents <= 0) {
                    return '请输入大于 0 的金额，例如 12.50';
                  }
                  return null;
                },
              ),
              if (_flow == FlowKind.excluded) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('这笔钱是', style: theme.textTheme.bodySmall),
                    const SizedBox(width: 12),
                    SegmentedButton<Direction>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: Direction.outflow,
                          label: Text('转出'),
                        ),
                        ButtonSegment(
                          value: Direction.inflow,
                          label: Text('转入'),
                        ),
                      ],
                      selected: {_direction},
                      onSelectionChanged: (selection) =>
                          setState(() => _direction = selection.first),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('不计入收支，但余额会按方向变动。', style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: _descriptionController,
                decoration: const InputDecoration(
                  labelText: '说明（可选）',
                  hintText: '例如 午饭、朋友代付',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _accountId,
                decoration: const InputDecoration(labelText: '账户'),
                items: [
                  for (final account in _accounts)
                    DropdownMenuItem(
                      value: account.id,
                      child: Text(
                        account.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const DropdownMenuItem(
                    value: _newAccount,
                    child: Text('其他（手动输入）'),
                  ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _accountId = value);
                },
              ),
              if (_customAccount) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _accountController,
                  decoration: const InputDecoration(
                    labelText: '账户名称',
                    hintText: '例如 现金、招商银行储蓄卡(1234)',
                  ),
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
                ),
              ],
              const SizedBox(height: 12),
              Text('资金转移（可选）', style: theme.textTheme.labelLarge),
              if (!_canTransfer)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '至少需要两个账户才能记录资金转移。',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              else ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('同时记录资金转移'),
                  subtitle: const Text('从自己的一个账户转到另一个账户，不计入收支'),
                  value: _transferOn,
                  onChanged: _toggleTransfer,
                ),
                if (_transferOn) ...[
                  DropdownButtonFormField<String>(
                    initialValue: _transferFromId,
                    decoration: const InputDecoration(labelText: '转出账户'),
                    items: [
                      for (final account in _accounts)
                        DropdownMenuItem(
                          value: account.id,
                          child: Text(
                            account.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _transferFromId = value);
                    },
                    validator: (value) =>
                        value == _transferToId ? '不能与转入账户相同' : null,
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: _transferToId,
                    decoration: const InputDecoration(labelText: '转入账户'),
                    items: [
                      for (final account in _accounts)
                        DropdownMenuItem(
                          value: account.id,
                          child: Text(
                            account.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _transferToId = value);
                    },
                    validator: (value) =>
                        value == _transferFromId ? '不能与转出账户相同' : null,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _transferAmountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '转移金额（元）',
                      hintText: '例如 100.00',
                      prefixText: '¥ ',
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final money = Money.tryParse(value ?? '');
                      if (money == null || money.cents <= 0) {
                        return '请输入大于 0 的转移金额';
                      }
                      return null;
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('需要补回'),
                    subtitle: const Text('之后要把这笔钱补回转出账户'),
                    value: _transferNeedsRepay,
                    onChanged: (value) =>
                        setState(() => _transferNeedsRepay = value ?? false),
                  ),
                  if (_transferNeedsRepay) _repayHint(theme),
                ],
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickDate,
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text(_dateLabel(_occurredAt)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickTime,
                      icon: const Icon(Icons.schedule, size: 16),
                      label: Text(_timeLabel(_occurredAt)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('添加')),
      ],
    );
  }
}

String _dateLabel(DateTime at) {
  final month = at.month.toString().padLeft(2, '0');
  final day = at.day.toString().padLeft(2, '0');
  return '${at.year}-$month-$day';
}

String _timeLabel(DateTime at) {
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}
