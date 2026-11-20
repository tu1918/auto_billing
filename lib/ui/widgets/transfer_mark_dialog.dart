import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';

/// 把已有流水标成资金转移时用户填写的内容。
final class TransferMarkInput {
  const TransferMarkInput({
    this.fromAccountId,
    this.toAccountId,
    required this.needsRepay,
  });

  final String? fromAccountId;
  final String? toAccountId;
  final bool needsRepay;
}

/// 现有流水改成资金转移时的设置：两侧账户与是否补回。
/// 这笔流水本身已经是其中一侧，这里只让用户补上另一侧；对侧流水由
/// 派生层补齐。
Future<TransferMarkInput?> showTransferMarkDialog(
  BuildContext context, {
  required Txn txn,
  required List<Account> accounts,
  Borrow? current,
}) {
  return showLedgerDialog<TransferMarkInput>(
    context: context,
    builder: (_) =>
        _TransferMarkDialog(txn: txn, accounts: accounts, current: current),
  );
}

class _TransferMarkDialog extends StatefulWidget {
  const _TransferMarkDialog({
    required this.txn,
    required this.accounts,
    this.current,
  });

  final Txn txn;
  final List<Account> accounts;

  /// 这笔流水已经设置的补回义务，用来回填两侧账户与勾选状态。
  final Borrow? current;

  @override
  State<_TransferMarkDialog> createState() => _TransferMarkDialogState();
}

class _TransferMarkDialogState extends State<_TransferMarkDialog> {
  final _formKey = GlobalKey<FormState>();

  late final List<Account> _accounts = [...widget.accounts]
    ..sort((a, b) => a.displayName.compareTo(b.displayName));
  late String? _fromId;
  late String? _toId;
  late bool _needsRepay;

  bool get _canPickAccounts => _accounts.length >= 2;

  @override
  void initState() {
    super.initState();
    final current = widget.current;
    _needsRepay = current != null && _canPickAccounts;
    if (current != null &&
        _exists(current.fromAccountId) &&
        _exists(current.toAccountId)) {
      _fromId = current.fromAccountId;
      _toId = current.toAccountId;
      return;
    }
    final other = _defaultOtherId();
    final outflow = widget.txn.direction == Direction.outflow;
    _fromId = outflow ? widget.txn.accountId : other;
    _toId = outflow ? other : widget.txn.accountId;
  }

  bool _exists(String? accountId) =>
      accountId != null && _accounts.any((account) => account.id == accountId);

  String? _defaultOtherId() {
    final others = _accounts
        .where((account) => account.id != widget.txn.accountId)
        .toList();
    if (others.isEmpty) return _accounts.firstOrNull?.id;
    final party = widget.txn.counterparty.trim();
    for (final account in others) {
      if (party.isNotEmpty && account.displayName == party) return account.id;
    }
    return others.first.id;
  }

  String _nameOf(String? accountId) {
    if (accountId == null) return '其他账户';
    return _accounts
            .where((account) => account.id == accountId)
            .firstOrNull
            ?.displayName ??
        accountId.replaceFirst('acct:', '');
  }

  void _submit() {
    if (_canPickAccounts && !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final from = _canPickAccounts ? _fromId : null;
    final to = _canPickAccounts ? _toId : null;
    if (_needsRepay && (from == null || to == null || from == to)) return;
    Navigator.of(context).pop(
      TransferMarkInput(
        fromAccountId: from,
        toAccountId: to,
        needsRepay: _needsRepay,
      ),
    );
  }

  Widget _repayHint(ThemeData theme) {
    if (!_needsRepay || !_canPickAccounts) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        '「${_nameOf(_fromId)}」需要补入 ¥ ${Money(widget.txn.amountCents)}，'
        '「${_nameOf(_toId)}」需要补出 ¥ ${Money(widget.txn.amountCents)}',
        style: theme.textTheme.bodySmall,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final side = widget.txn.direction == Direction.outflow ? '转出' : '转入';
    return AlertDialog(
      title: const Text('改为资金转移'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '这笔流水：「${_nameOf(widget.txn.accountId)}」$side '
                '¥ ${Money(widget.txn.amountCents)}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (!_canPickAccounts) ...[
                Text(
                  '至少需要两个账户才能设置资金转移的转出与补回。',
                  style: theme.textTheme.bodySmall,
                ),
              ] else ...[
                DropdownButtonFormField<String>(
                  initialValue: _fromId,
                  isExpanded: true,
                  menuMaxHeight: accountMenuMaxHeight,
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
                    setState(() => _fromId = value);
                  },
                  validator: (value) => value == _toId ? '不能与转入账户相同' : null,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _toId,
                  isExpanded: true,
                  menuMaxHeight: accountMenuMaxHeight,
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
                    setState(() => _toId = value);
                  },
                  validator: (value) => value == _fromId ? '不能与转出账户相同' : null,
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('需要补回'),
                  subtitle: const Text('之后要把这笔钱补回转出账户'),
                  value: _needsRepay,
                  onChanged: (value) =>
                      setState(() => _needsRepay = value ?? false),
                ),
                _repayHint(theme),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
