import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../domain/model/ledger_view.dart';
import '../pages/account_detail_page.dart';
import '../pages/account_management_page.dart';
import 'account_visuals.dart';
import 'add_account_dialog.dart';
import 'balance_dialog.dart';

/// 账户视图：列出所有资金位置，显示默认图标、余额、校准时间与待补回。
/// 添加、合并等管理动作集中在「账户管理」页。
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
    try {
      final name = await addAccountWithDialog(context, claim: widget.claim);
      if (name == null || !mounted) return;
      setState(() => _error = null);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已添加「$name」')));
      _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '添加账户失败：$error');
    }
  }

  Future<void> _openManagement() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountManagementPage(
          session: widget.session,
          claim: widget.claim,
          merge: widget.merge,
          onChanged: _refresh,
        ),
      ),
    );
    if (mounted) _refresh();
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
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
            TextButton.icon(
              onPressed: _openManagement,
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('管理'),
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
              '${accountTypeLabel(account.type)} · '
              '${accountBalanceText(account, balance)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              accountStatusText(account, pendingCents: position),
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
          '添加、合并等管理动作都在「管理」里。',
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
