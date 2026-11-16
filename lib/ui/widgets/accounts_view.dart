import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../pages/account_detail_page.dart';
import '../theme/ledger_theme.dart';
import 'account_visuals.dart';
import 'add_account_dialog.dart';
import 'ledger_money_text.dart';
import 'ledger_glass_card.dart';

enum _AccountAction { merge, ignore }

typedef _MergeChoice = ({String fromId, String intoId});

/// 账户视图：列出所有资金位置，显示默认图标、余额与待补回。
/// 注册与校准在账户详情里完成；这里只保留查看、合并与忽略。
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

  Future<void> _setIgnored(Account account, {required bool ignored}) async {
    try {
      final ids = await widget.accountPrefs.setIgnored(
        account.id,
        ignored: ignored,
      );
      if (!mounted) return;
      setState(() => _ignored = ids);
      widget.onChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ignored
                ? '已忽略「${account.displayName}」'
                : '已恢复「${account.displayName}」',
          ),
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _error = '更新忽略状态失败：$error');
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

  Future<void> _merge({String? fromAccountId}) async {
    final accounts = widget.session.view.accounts.toList()..sort(_byName);
    if (accounts.length < 2) return;

    final choice = await showDialog<_MergeChoice>(
      context: context,
      builder: (_) => _MergeAccountsDialog(
        accounts: accounts,
        initialFromId: fromAccountId,
      ),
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
      await _reloadIgnored();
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
    final accounts = view.accounts.toList()..sort(_byName);
    final unregistered = accounts
        .where((account) => !account.claimed && !_ignored.contains(account.id))
        .toList();
    final claimed = accounts.where((account) => account.claimed).toList();
    final ignored = accounts
        .where((account) => !account.claimed && _ignored.contains(account.id))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 112),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          _ErrorCard(message: _error!),
          const SizedBox(height: 12),
        ],
        Text('${accounts.length} 个账户', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        _AccountOverview(view: view, unregistered: unregistered.length),
        const SizedBox(height: 12),
        if (accounts.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: _busy ? null : _addAccount,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加账户'),
            ),
          ),
        const SizedBox(height: 20),
        if (accounts.isEmpty)
          _EmptyAccountsCard(onAdd: _addAccount, onImport: widget.onImport)
        else ...[
          if (unregistered.isNotEmpty) ...[
            const _SectionHeader(title: '未注册账户', caption: '登记当前余额后才计入总资产'),
            const SizedBox(height: 8),
            for (final account in unregistered)
              _accountTile(account, accountCount: accounts.length),
          ],
          if (claimed.isNotEmpty) ...[
            if (unregistered.isNotEmpty) const SizedBox(height: 16),
            const _SectionHeader(title: '我的账户'),
            const SizedBox(height: 8),
            for (final account in claimed)
              _accountTile(account, accountCount: accounts.length),
          ],
          if (ignored.isNotEmpty) ...[
            if (unregistered.isNotEmpty || claimed.isNotEmpty)
              const SizedBox(height: 16),
            const _SectionHeader(title: '已忽略账户', caption: '不影响账本，可以随时恢复'),
            const SizedBox(height: 8),
            for (final account in ignored) _ignoredTile(account),
          ],
        ],
      ],
    );
  }

  int _byName(Account a, Account b) => a.displayName.compareTo(b.displayName);

  Widget _accountTile(Account account, {required int accountCount}) {
    final view = widget.session.view;
    final position = view.borrowPositionsCents[account.id] ?? 0;
    final balance = view.balancesCents[account.id] ?? 0;
    final status = accountStatusText(account, pendingCents: position);
    final hasMenu = accountCount >= 2 || !account.claimed;
    final theme = Theme.of(context);

    return LedgerGlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: () => _openDetail(account),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: context.ledgerShapes.circular(14),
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
            if (status.isNotEmpty)
              Text(
                status,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
        isThreeLine: status.isNotEmpty,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              accountBalanceText(account, balance),
              style: theme.textTheme.labelLarge?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (hasMenu)
              PopupMenuButton<_AccountAction>(
                tooltip: '管理「${account.displayName}」',
                enabled: !_busy,
                padding: EdgeInsets.zero,
                iconSize: 20,
                onSelected: (action) => switch (action) {
                  _AccountAction.merge => _merge(fromAccountId: account.id),
                  _AccountAction.ignore => _setIgnored(account, ignored: true),
                },
                itemBuilder: (_) => [
                  if (accountCount >= 2)
                    const PopupMenuItem(
                      value: _AccountAction.merge,
                      child: Text('合并到其他账户…'),
                    ),
                  if (!account.claimed)
                    const PopupMenuItem(
                      value: _AccountAction.ignore,
                      child: Text('暂时忽略'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _ignoredTile(Account account) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: () => _openDetail(account),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: context.ledgerShapes.circular(14),
          ),
          child: Icon(
            accountIconOf(account.type),
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        title: Text(
          account.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${accountTypeLabel(account.type)} · 已忽略',
          style: theme.textTheme.bodySmall,
        ),
        trailing: TextButton(
          onPressed: _busy ? null : () => _setIgnored(account, ignored: false),
          child: const Text('恢复'),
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
    final liabilities = view.liabilitiesCents;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: context.ledgerShapes.cardRadius,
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
                if (liabilities > 0) ...[
                  const SizedBox(height: 2),
                  Text(
                    '总负债 ¥ ${Money(liabilities)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (unregistered > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    '$unregistered 个未注册账户',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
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
    return LedgerGlassCard(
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

class _MergeAccountsDialog extends StatefulWidget {
  const _MergeAccountsDialog({required this.accounts, this.initialFromId});

  final List<Account> accounts;
  final String? initialFromId;

  @override
  State<_MergeAccountsDialog> createState() => _MergeAccountsDialogState();
}

class _MergeAccountsDialogState extends State<_MergeAccountsDialog> {
  late String _fromId = widget.initialFromId ?? widget.accounts.first.id;
  late String _intoId = widget.accounts
      .firstWhere((account) => account.id != _fromId)
      .id;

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
          menuMaxHeight: accountMenuMaxHeight,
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
  const _SectionHeader({required this.title, this.caption});

  final String title;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        if (caption != null) ...[
          const SizedBox(height: 2),
          Text(caption!, style: theme.textTheme.bodySmall),
        ],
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
    return LedgerGlassCard(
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
