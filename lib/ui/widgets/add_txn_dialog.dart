import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';

/// 手动补记一条流水的输入。金额恒为正数，方向由状态决定。
final class ManualTxnInput {
  const ManualTxnInput({
    required this.accountHint,
    required this.amountCents,
    required this.flow,
    required this.direction,
    required this.occurredAt,
    required this.description,
  });

  final String accountHint;
  final int amountCents;
  final FlowKind flow;
  final Direction direction;
  final DateTime occurredAt;
  final String description;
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

  late final List<Account> _accounts = [...widget.accounts]
    ..sort((a, b) => a.displayName.compareTo(b.displayName));
  late final bool _startsWithAccount = _accounts.isNotEmpty;
  late String _accountId =
      _startsWithAccount ? _accounts.first.id : _newAccount;
  late DateTime _occurredAt = widget.now;
  FlowKind _flow = FlowKind.expense;
  Direction _direction = Direction.outflow;

  bool get _customAccount => _accountId == _newAccount;

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _accountController.dispose();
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

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;

    final hint = _customAccount
        ? _accountController.text.trim()
        : _accounts
            .firstWhere((account) => account.id == _accountId)
            .id
            .replaceFirst('acct:', '');
    Navigator.of(context).pop(
      ManualTxnInput(
        accountHint: hint,
        amountCents: money.cents,
        flow: _flow,
        direction: _direction,
        occurredAt: _occurredAt,
        description: _descriptionController.text.trim(),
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
