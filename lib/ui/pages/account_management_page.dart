import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import '../widgets/account_visuals.dart';
import '../widgets/add_account_dialog.dart';
import '../widgets/balance_dialog.dart';
import 'account_detail_page.dart';

enum _AccountAction { claim, merge, detail, ignore }

typedef _MergeChoice = ({String fromId, String intoId});

/// 统一的账户管理：添加、注册 / 校准、暂时忽略与合并都在这一页完成，
/// 账户视图本身只保留查看与快捷注册。
final class AccountManagementPage extends StatefulWidget {
  const AccountManagementPage({
    super.key,
    required this.session,
    required this.claim,
    required this.accountPrefs,
    required this.merge,
    this.onChanged,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final AccountPrefsUseCase accountPrefs;
  final MergeAccountsUseCase merge;
  final VoidCallback? onChanged;

  @override
  State<AccountManagementPage> createState() => _AccountManagementPageState();
}

class _AccountManagementPageState extends State<AccountManagementPage> {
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
                ? '已忽略「${account.displayName}」，可在「已忽略」里恢复'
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
    final view = widget.session.view;
    final accounts = view.accounts.toList()..sort(_byName);
    final unregistered = accounts.where((account) => !account.claimed).toList();
    final visible = unregistered
        .where((account) => !_ignored.contains(account.id))
        .toList();
    final ignored = unregistered
        .where((account) => _ignored.contains(account.id))
        .toList();
    final claimed = accounts.where((account) => account.claimed).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('账户管理'),
        actions: [
          if (accounts.length >= 2)
            TextButton.icon(
              onPressed: _busy ? null : () => _merge(),
              icon: const Icon(Icons.merge_type, size: 18),
              label: const Text('合并'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            _ErrorCard(message: _error!),
            const SizedBox(height: 12),
          ],
          _SummaryCard(
            view: view,
            total: accounts.length,
            unregistered: visible.length,
          ),
          const SizedBox(height: 12),
          if (accounts.isEmpty)
            _EmptyAccountsCard(onAdd: _addAccount)
          else ...[
            if (visible.isNotEmpty) ...[
              const _SectionHeader(title: '未注册账户', caption: '登记此刻的真实余额后才计入总资产'),
              const SizedBox(height: 8),
              for (final account in visible)
                _accountTile(account, accountCount: accounts.length),
            ],
            if (ignored.isNotEmpty) ...[
              if (visible.isNotEmpty) const SizedBox(height: 12),
              const _SectionHeader(
                title: '已忽略',
                caption: '只影响列表展示，不改账本；可以随时恢复',
              ),
              const SizedBox(height: 8),
              for (final account in ignored) _ignoredTile(account),
            ],
            if (claimed.isNotEmpty) ...[
              if (visible.isNotEmpty || ignored.isNotEmpty)
                const SizedBox(height: 12),
              const _SectionHeader(
                title: '已校准',
                caption: '校准以此刻为新的基准，之后的流水自动累加',
              ),
              const SizedBox(height: 8),
              for (final account in claimed)
                _accountTile(account, accountCount: accounts.length),
            ],
          ],
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _addAccount,
        icon: const Icon(Icons.add),
        label: const Text('添加账户'),
      ),
    );
  }

  int _byName(Account a, Account b) => a.displayName.compareTo(b.displayName);

  Widget _accountTile(Account account, {required int accountCount}) {
    final view = widget.session.view;
    final pending = view.borrowPositionsCents[account.id] ?? 0;
    final balance = view.balancesCents[account.id] ?? 0;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _openDetail(account),
        leading: CircleAvatar(child: Icon(accountIconOf(account.type))),
        title: Text(account.displayName),
        subtitle: Text(
          '${accountTypeLabel(account.type)} · '
          '${accountBalanceText(account, balance)}\n'
          '${accountStatusText(account, pendingCents: pending)}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        isThreeLine: true,
        trailing: PopupMenuButton<_AccountAction>(
          tooltip: '管理「${account.displayName}」',
          enabled: !_busy,
          onSelected: (action) => switch (action) {
            _AccountAction.claim => _claim(account),
            _AccountAction.merge => _merge(fromAccountId: account.id),
            _AccountAction.detail => _openDetail(account),
            _AccountAction.ignore => _setIgnored(account, ignored: true),
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: _AccountAction.claim,
              child: Text(account.claimed ? '校准余额…' : '注册并登记余额…'),
            ),
            PopupMenuItem(
              value: _AccountAction.merge,
              enabled: accountCount >= 2,
              child: const Text('合并到其他账户…'),
            ),
            const PopupMenuItem(
              value: _AccountAction.detail,
              child: Text('查看这个账户的流水'),
            ),
            if (!account.claimed)
              const PopupMenuItem(
                value: _AccountAction.ignore,
                child: Text('暂时忽略'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _ignoredTile(Account account) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(child: Icon(accountIconOf(account.type))),
        title: Text(account.displayName),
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

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.view,
    required this.total,
    required this.unregistered,
  });

  final LedgerView view;
  final int total;
  final int unregistered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$total 个账户', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    unregistered == 0
                        ? '总资产 ¥ ${Money(view.assetsCents)}'
                        : '$unregistered 个未注册 · 总资产 ¥ ${Money(view.assetsCents)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyAccountsCard extends StatelessWidget {
  const _EmptyAccountsCard({required this.onAdd});

  final VoidCallback onAdd;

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
            FilledButton.tonalIcon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('添加账户'),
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
