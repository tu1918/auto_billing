import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../pages/account_detail_page.dart';
import 'account_visuals.dart';
import 'balance_dialog.dart';

typedef _NewAccount = ({String name, AccountType type, int cents});
typedef _MergeChoice = ({String fromId, String intoId});

/// 账户视图：列出所有资金位置，显示默认图标、余额、校准时间与待补回。
final class AccountsView extends StatefulWidget {
  const AccountsView({
    super.key,
    required this.session,
    required this.claim,
    required this.merge,
    this.onChanged,
    this.onImport,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final MergeAccountsUseCase merge;
  final VoidCallback? onChanged;
  final VoidCallback? onImport;

  @override
  State<AccountsView> createState() => _AccountsViewState();
}

class _AccountsViewState extends State<AccountsView> {
  bool _busy = false;
  String? _error;

  void _refresh() {
    if (mounted) setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _claim(Account account) async {
    final view = widget.session.view;
    final initial = account.claimed ? (view.balancesCents[account.id] ?? 0) : 0;
    final cents = await showBalanceDialog(
      context,
      account: account,
      initialCents: initial,
      claiming: !account.claimed,
    );
    if (cents == null || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.claim(
        accountId: account.id,
        name: account.displayName,
        type: account.type,
        openingBalanceCents: cents,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已更新「${account.displayName}」的余额')));
      _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '更新余额失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addAccount() async {
    final result = await showDialog<_NewAccount>(
      context: context,
      builder: (_) => const _AddAccountDialog(),
    );
    if (result == null || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.claim(
        name: result.name,
        type: result.type,
        openingBalanceCents: result.cents,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已添加「${result.name}」')));
      _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '添加账户失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _merge() async {
    final accounts = widget.session.view.accounts.toList()..sort(_byName);
    final choice = await showDialog<_MergeChoice>(
      context: context,
      builder: (_) => _MergeAccountsDialog(accounts: accounts),
    );
    if (choice == null || !mounted) return;

    final target = accounts.where((account) => account.id == choice.intoId);
    final targetName = target.isEmpty ? '目标账户' : target.first.displayName;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.merge(
        fromAccountId: choice.fromId,
        intoAccountId: choice.intoId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已合并到「$targetName」')));
      _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '合并账户失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openDetail(Account account) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountDetailPage(
          session: widget.session,
          claim: widget.claim,
          accountId: account.id,
        ),
      ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = widget.session.view;
    final unclaimed =
        view.accounts.where((account) => !account.claimed).toList()
          ..sort(_byName);
    final claimed = view.accounts.where((account) => account.claimed).toList()
      ..sort(_byName);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          _ErrorCard(message: _error!),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Text(
              '${view.accounts.length} 个账户',
              style: theme.textTheme.titleMedium,
            ),
            const Spacer(),
            if (view.accounts.length >= 2)
              TextButton.icon(
                onPressed: _busy ? null : _merge,
                icon: const Icon(Icons.merge_type, size: 18),
                label: const Text('合并'),
              ),
            TextButton.icon(
              onPressed: _busy ? null : _addAccount,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const _IntroCard(),
        const SizedBox(height: 12),
        if (view.accounts.isEmpty)
          _EmptyAccountsCard(onAdd: _addAccount, onImport: widget.onImport)
        else ...[
          if (unclaimed.isNotEmpty) ...[
            const _SectionHeader(title: '待认领', caption: '设好当前余额后才会计入总资产'),
            const SizedBox(height: 8),
            for (final account in unclaimed) _accountTile(account),
          ],
          if (claimed.isNotEmpty) ...[
            const SizedBox(height: 8),
            const _SectionHeader(
              title: '已校准',
              caption: '「校准」以此刻为新的基准，之后的流水自动累加',
            ),
            const SizedBox(height: 8),
            for (final account in claimed) _accountTile(account),
          ],
        ],
      ],
    );
  }

  int _byName(Account a, Account b) => a.displayName.compareTo(b.displayName);

  Widget _accountTile(Account account) {
    final view = widget.session.view;
    final position = view.borrowPositionsCents[account.id] ?? 0;
    final balance = view.balancesCents[account.id] ?? 0;

    final status = [
      if (!account.claimed)
        '未认领 · 不计入总资产'
      else
        '校准于 ${_dateTimeText(account.openingBalanceAt)}',
      if (account.isInvestment) '现金成本口径',
      if (position > 0)
        '待收回 ¥ ${Money(position)}'
      else if (position < 0)
        '待归还 ¥ ${Money(-position)}',
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _openDetail(account),
        leading: CircleAvatar(child: Icon(accountIconOf(account.type))),
        title: Text(account.displayName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${accountTypeLabel(account.type)} · ${_balanceText(account, balance)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (status.isNotEmpty)
              Text(
                status.join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        isThreeLine: true,
        trailing: TextButton(
          onPressed: _busy ? null : () => _claim(account),
          child: Text(account.claimed ? '校准' : '认领'),
        ),
      ),
    );
  }

  String _balanceText(Account account, int cents) {
    if (account.isLiability) {
      return cents <= 0 ? '负债 ¥ ${Money(cents.abs())}' : '余额 ¥ ${Money(cents)}';
    }
    return '¥ ${Money(cents)}';
  }
}

String _dateTimeText(DateTime? date) {
  if (date == null) return '未知时间';
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '${date.year}-$month-$day $hour:$minute';
}

class _IntroCard extends StatelessWidget {
  const _IntroCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          '账单里没有余额。这里显示「最近一次校准 + 之后的流水」；'
          '点「认领」或「校准」填入你此刻看到的真实余额。'
          '理财与零钱通按现金成本口径，不是市值。',
          style: theme.textTheme.bodySmall,
        ),
      ),
    );
  }
}

class _EmptyAccountsCard extends StatelessWidget {
  const _EmptyAccountsCard({required this.onAdd, this.onImport});

  final VoidCallback onAdd;
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('还没有账户'),
            const SizedBox(height: 8),
            const Text('先导入账单，或手动添加一个只有余额的账户。'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onImport != null)
                  FilledButton.icon(
                    onPressed: onImport,
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('导入账单'),
                  ),
                FilledButton.tonalIcon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: const Text('添加账户'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog();

  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _balanceController = TextEditingController();
  AccountType _type = AccountType.wechatWallet;

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('添加账户'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '账户名称',
                  hintText: '例如 零钱通',
                ),
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? '请输入账户名称' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AccountType>(
                initialValue: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '账户类型'),
                items: [
                  for (final type in AccountType.values)
                    DropdownMenuItem(
                      value: type,
                      child: Text(accountTypeLabel(type)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _type = value);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _balanceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: '当前余额（元）',
                  hintText: '例如 1234.56',
                ),
                validator: (value) => Money.tryParse(value ?? '') == null
                    ? '请输入有效金额，例如 1234.56'
                    : null,
              ),
              const SizedBox(height: 12),
              Text(
                '名称尽量与账单里的支付方式一致，例如「零钱」「零钱通」'
                '「招商银行储蓄卡(1234)」，否则之后导入可能识别成两个账户。'
                '已经分成两个账户时，可以用「合并」把它们并回来。',
                style: theme.textTheme.bodySmall,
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
        FilledButton(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            final money = Money.tryParse(_balanceController.text);
            if (money == null) return;
            Navigator.of(context).pop((
              name: _nameController.text.trim(),
              type: _type,
              cents: money.cents,
            ));
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}

class _MergeAccountsDialog extends StatefulWidget {
  const _MergeAccountsDialog({required this.accounts});

  final List<Account> accounts;

  @override
  State<_MergeAccountsDialog> createState() => _MergeAccountsDialogState();
}

class _MergeAccountsDialogState extends State<_MergeAccountsDialog> {
  late String _fromId = widget.accounts.first.id;
  late String _intoId = widget.accounts[1].id;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final targets = widget.accounts
        .where((account) => account.id != _fromId)
        .toList();

    return AlertDialog(
      title: const Text('合并账户'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _AccountDropdown(
              label: '要合并的账户',
              value: _fromId,
              accounts: widget.accounts,
              onChanged: (value) {
                setState(() {
                  _fromId = value;
                  if (_intoId == value) {
                    _intoId = widget.accounts
                        .firstWhere((account) => account.id != value)
                        .id;
                  }
                });
              },
            ),
            const SizedBox(height: 12),
            _AccountDropdown(
              label: '合并到',
              value: _intoId,
              accounts: targets,
              onChanged: (value) => setState(() => _intoId = value),
            ),
            const SizedBox(height: 12),
            Text(
              '合并后原账户的流水会归到目标账户；目标账户有校准记录时以目标账户为准，'
              '否则沿用原账户。两个账户的余额不会自动相加，合并后请校准一次。合并不可撤销。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop((fromId: _fromId, intoId: _intoId)),
          child: const Text('合并'),
        ),
      ],
    );
  }
}

class _AccountDropdown extends StatelessWidget {
  const _AccountDropdown({
    required this.label,
    required this.value,
    required this.accounts,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<Account> accounts;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          items: [
            for (final account in accounts)
              DropdownMenuItem(
                value: account.id,
                child: Text(
                  '${account.displayName} · ${accountTypeLabel(account.type)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.caption});

  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(caption, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: colors.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
