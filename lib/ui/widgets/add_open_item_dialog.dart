import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';
import 'account_visuals.dart';
import 'party_picker.dart';
import './ledger_list_tile.dart';
import 'ledger_dropdown.dart';

enum OpenItemKind { receivable, payable }

/// 手动添加一笔对外往来。金额恒为正数；[accountId] 为空表示只记欠条，
/// 不动任何账户余额。
typedef OpenItemInput = ({
  OpenItemKind kind,
  String party,
  bool partyIsNew,
  int amountCents,
  DateTime borrowedAt,
  DateTime? dueAt,
  String reason,
  String? accountId,
});

Future<OpenItemInput?> showAddOpenItemDialog(
  BuildContext context, {
  required OpenItemKind kind,
  required LedgerView view,
  required DateTime now,
  String? initialParty,
}) {
  return showLedgerModalBottomSheet<OpenItemInput>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _AddOpenItemDialog(
      kind: kind,
      view: view,
      now: now,
      initialParty: initialParty,
    ),
  );
}

class _AddOpenItemDialog extends StatefulWidget {
  const _AddOpenItemDialog({
    required this.kind,
    required this.view,
    required this.now,
    this.initialParty,
  });

  final OpenItemKind kind;
  final LedgerView view;
  final DateTime now;
  final String? initialParty;

  @override
  State<_AddOpenItemDialog> createState() => _AddOpenItemDialogState();
}

class _AddOpenItemDialogState extends State<_AddOpenItemDialog> {
  static const _noAccount = '';

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _reasonController = TextEditingController();

  late final List<Account> _accounts = [...widget.view.accounts]
    ..sort((a, b) => a.displayName.compareTo(b.displayName));

  late DateTime _borrowedAt = DateTime(
    widget.now.year,
    widget.now.month,
    widget.now.day,
  );
  DateTime? _dueAt;
  String _accountId = _noAccount;
  String? _party;
  bool _partyIsNew = false;

  bool get _payable => widget.kind == OpenItemKind.payable;

  /// 从对象详情进来时对象已经确定，不再允许改选。
  bool get _partyLocked => (widget.initialParty?.trim() ?? '').isNotEmpty;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialParty?.trim();
    if (initial != null && initial.isNotEmpty) _party = initial;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  String _dateText(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  Future<void> _pickParty() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selection = await showPartyPicker(
      context,
      view: widget.view,
      initial: _party,
    );
    if (selection == null || !mounted) return;
    setState(() {
      _party = selection.name;
      _partyIsNew = selection.isNew;
    });
  }

  Future<void> _pickBorrowedAt() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDatePicker(
      context: context,
      initialDate: _borrowedAt,
      firstDate: DateTime(2000),
      lastDate: widget.now.add(const Duration(days: 365)),
      helpText: _payable ? '选择借入日期' : '选择借出日期',
    );
    if (picked == null || !mounted) return;
    setState(() => _borrowedAt = picked);
  }

  Future<void> _pickDueAt() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? _borrowedAt,
      firstDate: DateTime(2000),
      lastDate: widget.now.add(const Duration(days: 3650)),
      helpText: _payable ? '选择约定还款日期' : '选择约定归还日期',
    );
    if (picked == null || !mounted) return;
    setState(() => _dueAt = picked);
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final money = Money.tryParse(_amountController.text);
    if (money == null || money.cents <= 0) return;
    final party = _party?.trim() ?? '';
    if (party.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择往来对象')));
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop((
      kind: widget.kind,
      party: party,
      partyIsNew: _partyIsNew,
      amountCents: money.cents,
      borrowedAt: _borrowedAt,
      dueAt: _dueAt,
      reason: _reasonController.text.trim(),
      accountId: _accountId == _noAccount ? null : _accountId,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = _payable ? '添加待还' : '添加待收';
    final amountLabel = _payable ? '借入金额（元）' : '借出金额（元）';

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LedgerListTile(
                        key: const ValueKey('open-item-party'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.person_outline),
                        title: Text(_party ?? (_payable ? '选择还款对象' : '选择待收对象')),
                        subtitle: Text(
                          _partyLocked
                              ? '这笔往来固定记在这个对象下'
                              : (_payable ? '钱是向谁借的' : '钱借给了谁 / 替谁垫付'),
                        ),
                        trailing: _partyLocked
                            ? null
                            : const Icon(Icons.chevron_right),
                        onTap: _partyLocked ? null : _pickParty,
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _amountController,
                        autofocus: true,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: amountLabel,
                          hintText: '例如 500.00',
                          prefixText: '¥ ',
                        ),
                        validator: (value) {
                          final money = Money.tryParse(value ?? '');
                          if (money == null || money.cents <= 0) {
                            return '请输入大于 0 的金额，例如 500.00';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Text(
                            _payable ? '借入日期' : '借出日期',
                            style: theme.textTheme.bodyMedium,
                          ),
                          const Spacer(),
                          ActionChip(
                            avatar: const Icon(Icons.calendar_today, size: 15),
                            label: Text(_dateText(_borrowedAt)),
                            onPressed: _pickBorrowedAt,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            _payable ? '约定还款日期' : '约定归还日期',
                            style: theme.textTheme.bodyMedium,
                          ),
                          const Spacer(),
                          if (_dueAt != null)
                            ActionChip(
                              avatar: const Icon(Icons.event, size: 15),
                              label: Text(_dateText(_dueAt!)),
                              onPressed: _pickDueAt,
                            )
                          else
                            TextButton(
                              onPressed: _pickDueAt,
                              child: const Text('设置'),
                            ),
                          if (_dueAt != null)
                            IconButton(
                              tooltip: '取消日期',
                              onPressed: () => setState(() => _dueAt = null),
                              icon: const Icon(Icons.close, size: 18),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_accounts.isNotEmpty)
                        LedgerSelect<String>(
                          initialValue: _accountId,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: _payable ? '到账账户（可选）' : '出账账户（可选）',
                            helperText: _payable
                                ? '选了账户会记一笔借入，但不计入收入'
                                : '选了账户会记一笔借出，但不计入支出',
                          ),
                          items: [
                            DropdownMenuItem(
                              value: _noAccount,
                              child: Text(_payable ? '不指定，只记欠条' : '不指定，只记应收'),
                            ),
                            for (final account in _accounts)
                              DropdownMenuItem(
                                value: account.id,
                                child: Row(
                                  children: [
                                    Icon(accountIconOf(account.type), size: 18),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        account.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _accountId = value ?? _noAccount),
                        ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _reasonController,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: '说明（可选）',
                          hintText: '例如 周转、房租押金',
                        ),
                        onFieldSubmitted: (_) => _submit(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(onPressed: _submit, child: Text(title)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
