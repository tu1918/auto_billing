import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../domain/model/ledger_view.dart';
import '../pages/account_detail_page.dart';
import '../pages/account_management_page.dart';
import 'account_visuals.dart';
import 'add_account_dialog.dart';
import 'balance_dialog.dart';
import 'ledger_money_text.dart';

/// 账户视图：列出所有资金位置，显示默认图标、余额、校准时间与待补回。
/// 添加、合并等管理动作集中在「账户管理」页。
final class AccountsView extends StatefulWidget {
  const AccountsView({
    super.key,
    required this.session,
    required this.claim,
    required this.accountPrefs,
    required this.merge,
    this.onChanged,
    this.onImport,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final AccountPrefsUseCase accountPrefs;
  final MergeAccountsUseCase merge;
  final VoidCallback? onChanged;
  final VoidCallback? onImport;

  @override
  State<AccountsView> createState() => _AccountsViewState();
}

class _AccountsViewState extends State<AccountsView> {
  bool _busy = false;
  String? _error;
  Set<String> _ignored = const {};

  @override
  void initState() {
    super.initState();
    _reloadIgnored();
  }

  Future<void> _reloadIgnored() async {
    final ignored = await widget.accountPrefs.loadIgnored();
    if (mounted) setState(() => _ignored = ignored);
  }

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
          accountPrefs: widget.accountPrefs,
          merge: widget.merge,
          onChanged: _refresh,
        ),
      ),
    );
    if (mounted) {
      _refresh();
      await _reloadIgnored();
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
    final unregistered =
        view.accounts.where((account) => !account.claimed).toList()
          ..sort(_byName);
    final visible = unregistered
        .where((account) => !_ignored.contains(account.id))
        .toList();
    final ignoredCount = unregistered.length - visible.length;
    final claimed = view.accounts.where((account) => account.claimed).toList()
      ..sort(_byName);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 112),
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
        const SizedBox(height: 8),
        _AccountOverview(view: view, unregistered: visible.length),
        const SizedBox(height: 12),
        if (view.accounts.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: _busy ? null : _addAccount,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加账户'),
            ),
          ),
        const SizedBox(height: 12),
        Text('余额 = 最近一次校准 + 之后的流水', style: theme.textTheme.bodySmall),
        const SizedBox(height: 20),
        if (view.accounts.isEmpty)
          _EmptyAccountsCard(onAdd: _addAccount, onImport: widget.onImport)
        else ...[
          if (visible.isNotEmpty) ...[
            const _SectionHeader(
              title: '未注册账户',
              caption: '登记当前余额后才计入总资产',
            ),
            const SizedBox(height: 8),
            for (final account in visible) _accountTile(account),
          ],
          if (ignoredCount > 0) ...[
            const SizedBox(height: 4),
            Text(
              '已忽略 $ignoredCount 个未注册账户，可在「管理」里恢复',
              style: theme.textTheme.bodySmall,
            ),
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

    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: () => _openDetail(account),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            accountIconOf(account.type),
            color: theme.colorScheme.primary,
          ),
        ),
        title: Text(
          account.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 3),
            Text(
              accountTypeLabel(account.type),
              style: theme.textTheme.bodySmall,
            ),
            Text(
              accountStatusText(account, pendingCents: position),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              accountBalanceText(account, balance),
              style: theme.textTheme.labelLarge?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            TextButton(
              onPressed: _busy ? null : () => _claim(account),
              style: TextButton.styleFrom(
                minimumSize: const Size(52, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(account.claimed ? '校准' : '注册'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountOverview extends StatelessWidget {
  const _AccountOverview({required this.view, required this.unregistered});

  final LedgerView view;
  final int unregistered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(
            Icons.account_balance_wallet_outlined,
            color: colors.primary,
            size: 28,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('账户资产', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                LedgerMoneyText(view.assetsCents, size: 28),
                const SizedBox(height: 4),
                if (unregistered > 0)
                  Text('$unregistered 个未注册账户', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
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
