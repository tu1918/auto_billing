import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/delete_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/theme/theme_tokens.dart';
import '../pages/account_detail_page.dart';
import '../pages/open_items_page.dart';
import '../pages/receivable_parties_page.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_visuals.dart';
import 'account_merge_dialog.dart';
import 'add_account_dialog.dart';
import 'ledger_empty_state.dart';
import 'ledger_glass_card.dart';
import './ledger_list_tile.dart';
import 'ledger_dropdown.dart';

enum _AccountAction { merge, ignore, delete }

/// 账户视图：列出所有资金位置，显示默认图标、余额与待补回。
/// 注册与校准在账户详情里完成；这里只保留查看、合并与忽略。
final class AccountsView extends StatefulWidget {
  const AccountsView({
    super.key,
    required this.session,
    required this.claim,
    required this.accountPrefs,
    required this.merge,
    this.header,
    this.onChanged,
    this.onImport,
    this.batchMode = false,
    this.onBatchExit,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final AccountPrefsUseCase accountPrefs;
  final MergeAccountsUseCase merge;

  /// 列表顶部的固定内容，例如总资产卡片。
  final Widget? header;
  final VoidCallback? onChanged;
  final VoidCallback? onImport;

  /// 首页工具栏启动的批量模式。
  final bool batchMode;
  final VoidCallback? onBatchExit;

  @override
  State<AccountsView> createState() => _AccountsViewState();
}

class _AccountsViewState extends State<AccountsView> {
  bool _busy = false;
  bool _batchBusy = false;
  String? _error;
  Set<String> _ignored = const {};
  Set<String> _batchSelected = {};

  @override
  void initState() {
    super.initState();
    _reloadIgnored();
  }

  @override
  void didUpdateWidget(covariant AccountsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.batchMode && oldWidget.batchMode) _batchSelected = {};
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

  /// 长按账户行弹出的操作，和流水行一样以按下点为锚点。
  Future<void> _showAccountActionMenu(
    Account account, {
    required int accountCount,
    Offset? globalPosition,
  }) async {
    if (_busy) return;
    final colors = Theme.of(context).colorScheme;
    final action = await showMenu<_AccountAction>(
      context: context,
      position: ledgerMenuAnchor(context, globalPosition),
      constraints: const BoxConstraints(
        minWidth: 168,
        maxHeight: kLedgerMenuMaxHeight,
      ),
      items: [
        if (accountCount >= 2)
          const PopupMenuItem(
            value: _AccountAction.merge,
            height: 44,
            child: Row(
              children: [
                Icon(Icons.call_merge, size: 20),
                SizedBox(width: 12),
                Text('合并到其他账户…'),
              ],
            ),
          ),
        if (!account.claimed)
          const PopupMenuItem(
            value: _AccountAction.ignore,
            height: 44,
            child: Row(
              children: [
                Icon(Icons.visibility_off_outlined, size: 20),
                SizedBox(width: 12),
                Text('暂时忽略'),
              ],
            ),
          ),
        const PopupMenuDivider(height: 8),
        PopupMenuItem(
          value: _AccountAction.delete,
          height: 44,
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 20, color: colors.error),
              const SizedBox(width: 12),
              Text('删除账户…', style: TextStyle(color: colors.error)),
            ],
          ),
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case _AccountAction.merge:
        await _merge(fromAccountId: account.id);
      case _AccountAction.ignore:
        await _setIgnored(account, ignored: true);
      case _AccountAction.delete:
        await _deleteAccount(account);
      case null:
        break;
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

  Future<void> _deleteAccount(Account account) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除「${account.displayName}」？'),
        content: const Text(
          '只删除账户本身，不会删除流水。这些流水会保留在账本里并继续计入收支统计，'
          '只是账户不再出现在账户列表。删除后可以用同名账户重新添加。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await DeleteAccountUseCase(session: widget.session)(account.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已删除「${account.displayName}」')));
      await _reloadIgnored();
      _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '删除账户失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _merge({String? fromAccountId}) async {
    final liveAccounts =
        widget.session.view.accounts
            .where((account) => !account.deleted)
            .toList()
          ..sort(_byName);
    if (liveAccounts.length < 2) return;
    final choice = await showAccountMergeDialog(
      context,
      accounts: liveAccounts,
      initialFromIds: fromAccountId == null ? const {} : {fromAccountId},
    );
    if (choice == null || !mounted) return;
    final target = liveAccounts
        .where((account) => account.id == choice.intoId)
        .firstOrNull;
    final targetName = target?.displayName ?? '目标账户';
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.merge.callMany(
        fromAccountIds: choice.fromIds,
        intoAccountId: choice.intoId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已合并到「$targetName」')));
      await _reloadIgnored();
      _refresh();
    } catch (error) {
      if (mounted) _error = '合并账户失败：$error';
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

  Future<void> _openItems({int initialTab = 0}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OpenItemsPage(
          session: widget.session,
          initialTab: initialTab,
          onOpenAccount: _openDetail,
          onChanged: _refresh,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openParties() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReceivablePartiesPage(
          session: widget.session,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _toggleBatch(String accountId) {
    setState(() {
      if (!_batchSelected.add(accountId)) _batchSelected.remove(accountId);
    });
  }

  Future<void> _batchIgnore(Set<String> ids, {required bool ignored}) async {
    if (ids.isEmpty || _busy) return;
    setState(() => _batchBusy = true);
    try {
      var saved = <String>{};
      for (final id in ids) {
        saved = await widget.accountPrefs.setIgnored(id, ignored: ignored);
      }
      if (!mounted) return;
      setState(() {
        _ignored = saved;
        _batchSelected.clear();
      });
      widget.onChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ignored ? '已忽略 ${ids.length} 个账户' : '已恢复 ${ids.length} 个账户',
          ),
        ),
      );
    } catch (error) {
      if (mounted) _error = '批量更新忽略状态失败：$error';
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchDelete(Set<String> ids) async {
    if (ids.isEmpty || _busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除 ${ids.length} 个账户？'),
        content: const Text('只删除账户本身，不会删除流水。流水仍保留并继续计入收支统计。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('account-batch-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _batchBusy = true);
    try {
      for (final id in ids) {
        await DeleteAccountUseCase(session: widget.session)(id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已删除 ${ids.length} 个账户')));
      await _reloadIgnored();
      _refresh();
    } catch (error) {
      if (mounted) _error = '批量删除账户失败：$error';
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchMerge() async {
    if (_batchSelected.length < 2 || _busy) return;
    final liveAccounts =
        widget.session.view.accounts
            .where((account) => !account.deleted)
            .toList()
          ..sort(_byName);
    final choice = await showAccountMergeDialog(
      context,
      accounts: liveAccounts,
      initialFromIds: _batchSelected,
    );
    if (choice == null || !mounted) return;
    setState(() => _batchBusy = true);
    try {
      await widget.merge.callMany(
        fromAccountIds: choice.fromIds,
        intoAccountId: choice.intoId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已合并 ${choice.fromIds.length} 个账户')),
      );
      await _reloadIgnored();
      _refresh();
    } catch (error) {
      if (mounted) _error = '批量合并账户失败：$error';
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Widget _batchBar() {
    final colors = Theme.of(context).colorScheme;
    final canMerge = _batchSelected.length >= 2;
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: colors.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('account-batch-exit'),
                tooltip: '退出批量操作',
                onPressed: widget.onBatchExit,
                icon: const Icon(Icons.close, size: 20),
              ),
              Text('已选 ${_batchSelected.length} 个账户'),
              const Spacer(),
              TextButton(
                key: const ValueKey('account-batch-ignore'),
                onPressed: _batchSelected.isEmpty || _batchBusy
                    ? null
                    : () => _batchIgnore({..._batchSelected}, ignored: true),
                child: const Text('忽略'),
              ),
              TextButton(
                key: const ValueKey('account-batch-restore'),
                onPressed: _batchSelected.isEmpty || _batchBusy
                    ? null
                    : () => _batchIgnore({..._batchSelected}, ignored: false),
                child: const Text('恢复'),
              ),
              OutlinedButton(
                key: const ValueKey('account-batch-merge'),
                onPressed: canMerge && !_batchBusy ? _batchMerge : null,
                child: const Text('合并'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('account-batch-delete'),
                onPressed: _batchSelected.isEmpty || _batchBusy
                    ? null
                    : () => _batchDelete({..._batchSelected}),
                child: const Text('删除'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = widget.session.view;
    final accounts = view.accounts.where((account) => !account.deleted).toList()
      ..sort(_byName);
    final unregistered = accounts
        .where((account) => !account.claimed && !_ignored.contains(account.id))
        .toList();
    final claimed = accounts.where((account) => account.claimed).toList();
    final mine = claimed.where((account) => !account.isLiability).toList();
    final payables = claimed.where((account) => account.isLiability).toList();
    final ignored = accounts
        .where((account) => !account.claimed && _ignored.contains(account.id))
        .toList();
    final parties = _partyBalances(view);
    final internalPending = view.borrows
        .where(
          (borrow) =>
              borrow.isInternal &&
              !borrow.isSettled &&
              !borrow.cancelled &&
              borrow.outstandingCents > 0,
        )
        .fold(0, (sum, borrow) => sum + borrow.outstandingCents);

    final listView = ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 168),
      children: [
        if (widget.header != null) ...[
          widget.header!,
          const SizedBox(height: 12),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          _ErrorCard(message: _error!),
          const SizedBox(height: 12),
        ],
        Text('${accounts.length} 个账户', style: theme.textTheme.titleMedium),
        if (view.liabilitiesCents > 0 || unregistered.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                if (view.liabilitiesCents > 0)
                  '总负债 ¥ ${Money(view.liabilitiesCents)}',
                if (unregistered.isNotEmpty) '${unregistered.length} 个未注册账户',
              ].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const SizedBox(height: 12),
        if (accounts.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _addAccount,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加账户'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('accounts-open-items'),
                  onPressed: _busy ? null : _openItems,
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('待收 / 待还'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20),
        if (accounts.isEmpty)
          LedgerEmptyState(
            icon: Icons.account_balance_wallet_outlined,
            title: '还没有账户',
            message: '先导入账单，或手动添加一个只有余额的账户。',
            actions: [
              if (widget.onImport != null)
                FilledButton.icon(
                  onPressed: widget.onImport,
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('导入账单'),
                ),
              OutlinedButton.icon(
                onPressed: _addAccount,
                icon: const Icon(Icons.add),
                label: const Text('添加账户'),
              ),
              OutlinedButton.icon(
                onPressed: _openItems,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('待收 / 待还'),
              ),
            ],
          )
        else ...[
          if (unregistered.isNotEmpty) ...[
            const _SectionHeader(title: '未注册账户', caption: '登记当前余额后才计入总资产'),
            const SizedBox(height: 8),
            for (final account in unregistered)
              _accountTile(account, accountCount: accounts.length),
          ],
          if (mine.isNotEmpty) ...[
            if (unregistered.isNotEmpty) const SizedBox(height: 16),
            const _SectionHeader(title: '我的账户'),
            const SizedBox(height: 8),
            for (final account in mine)
              _accountTile(account, accountCount: accounts.length),
          ],
          if (view.parties.parties.isNotEmpty ||
              parties.isNotEmpty ||
              internalPending > 0) ...[
            const SizedBox(height: 16),
            _SectionHeader(
              title: '待收',
              caption: '对外垫付 / 借出，未计入总资产',
              action: TextButton(
                key: const ValueKey('accounts-manage-parties'),
                onPressed: _openParties,
                child: const Text('管理对象'),
              ),
            ),
            const SizedBox(height: 8),
            for (final party in parties) _partyTile(party),
            if (internalPending > 0)
              _pendingTransferTile(
                title: '账户间待补回',
                caption: '合并看净资产时相互抵消',
                cents: internalPending,
                initialTab: 0,
              ),
          ],
          if (payables.isNotEmpty || internalPending > 0) ...[
            const SizedBox(height: 16),
            const _SectionHeader(title: '待还', caption: '欠款与账户间待归还'),
            const SizedBox(height: 8),
            for (final account in payables)
              _accountTile(account, accountCount: accounts.length),
            if (internalPending > 0)
              _pendingTransferTile(
                title: '账户间待归还',
                caption: '与待收成对，不计入净资产',
                cents: internalPending,
                initialTab: 1,
              ),
          ],
          if (ignored.isNotEmpty) ...[
            const SizedBox(height: 16),
            const _SectionHeader(title: '已忽略账户', caption: '不影响账本，可以随时恢复'),
            const SizedBox(height: 8),
            for (final account in ignored) _ignoredTile(account),
          ],
        ],
      ],
    );
    if (!widget.batchMode) return listView;
    return Stack(
      children: [
        Positioned.fill(child: listView),
        Positioned(left: 0, right: 0, bottom: 96, child: _batchBar()),
      ],
    );
  }

  List<_PartyBalance> _partyBalances(LedgerView view) {
    final byName = <String, _PartyBalance>{
      for (final party in view.parties.selectable)
        party.name: _PartyBalance(name: party.name, cents: 0, count: 0),
    };
    for (final borrow in view.borrows) {
      if (!borrow.isExternalReceivable ||
          borrow.isSettled ||
          borrow.cancelled ||
          borrow.outstandingCents <= 0) {
        continue;
      }
      final raw = borrow.externalParty?.trim() ?? '';
      final name = raw.isEmpty ? '外部' : raw;
      final current = byName[name];
      byName[name] = _PartyBalance(
        name: name,
        cents: (current?.cents ?? 0) + borrow.outstandingCents,
        count: (current?.count ?? 0) + 1,
      );
    }
    final list = byName.values.toList()
      ..sort((a, b) {
        final byAmount = b.cents.compareTo(a.cents);
        return byAmount != 0 ? byAmount : a.name.compareTo(b.name);
      });
    return list;
  }

  Widget _partyTile(_PartyBalance party) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      kind: ThemeComponentKind.accountRow,
      margin: const EdgeInsets.only(bottom: 10),
      child: LedgerListTile(
        kind: null,
        styleKind: ThemeComponentKind.accountRow,
        onTap: () => _openItems(),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: theme.colorScheme.tertiaryContainer,
            borderRadius: context.ledgerShapes.circular(14),
          ),
          child: Icon(
            Icons.badge_outlined,
            color: theme.colorScheme.onTertiaryContainer,
          ),
        ),
        title: Text(party.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          party.count == 0 ? '暂无待收' : '${party.count} 笔待收 · 未计入总资产',
          style: theme.textTheme.bodySmall,
        ),
        trailing: Text(
          '¥ ${Money(party.cents)}',
          style: theme.textTheme.labelLarge?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _pendingTransferTile({
    required String title,
    required String caption,
    required int cents,
    required int initialTab,
  }) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      kind: ThemeComponentKind.accountRow,
      margin: const EdgeInsets.only(bottom: 10),
      child: LedgerListTile(
        kind: null,
        styleKind: ThemeComponentKind.accountRow,
        onTap: () => _openItems(initialTab: initialTab),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: Icon(
          Icons.swap_horiz,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        title: Text(title),
        subtitle: Text(caption, style: theme.textTheme.bodySmall),
        trailing: Text(
          '¥ ${Money(cents)}',
          style: theme.textTheme.labelLarge?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  int _byName(Account a, Account b) => a.displayName.compareTo(b.displayName);

  Widget _accountTile(Account account, {required int accountCount}) {
    final view = widget.session.view;
    final position = view.borrowPositionsCents[account.id] ?? 0;
    final balance = view.balancesCents[account.id] ?? 0;
    final status = accountStatusText(account, pendingCents: position);
    final theme = Theme.of(context);

    return LedgerGlassCard(
      kind: ThemeComponentKind.accountRow,
      margin: const EdgeInsets.only(bottom: 10),
      child: LedgerListTile(
        kind: null,
        styleKind: ThemeComponentKind.accountRow,
        key: ValueKey('account-row-${account.id}'),
        onTap: widget.batchMode
            ? () => _toggleBatch(account.id)
            : () => _openDetail(account),
        onLongPressAt: widget.batchMode
            ? null
            : (position) => _showAccountActionMenu(
                account,
                accountCount: accountCount,
                globalPosition: position,
              ),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: widget.batchMode
            ? Checkbox(
                key: ValueKey('account-batch-select-${account.id}'),
                value: _batchSelected.contains(account.id),
                onChanged: (_) => _toggleBatch(account.id),
              )
            : Container(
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
        trailing: Text(
          accountBalanceText(account, balance),
          style: theme.textTheme.labelLarge?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _ignoredTile(Account account) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      kind: ThemeComponentKind.accountRow,
      margin: const EdgeInsets.only(bottom: 10),
      child: LedgerListTile(
        kind: null,
        styleKind: ThemeComponentKind.accountRow,
        onTap: widget.batchMode
            ? () => _toggleBatch(account.id)
            : () => _openDetail(account),
        contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        leading: widget.batchMode
            ? Checkbox(
                key: ValueKey('account-batch-select-${account.id}'),
                value: _batchSelected.contains(account.id),
                onChanged: (_) => _toggleBatch(account.id),
              )
            : Container(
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
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _setIgnored(account, ignored: false),
              child: const Text('恢复'),
            ),
            IconButton(
              tooltip: '删除「${account.displayName}」',
              onPressed: _busy ? null : () => _deleteAccount(account),
              icon: const Icon(Icons.delete_outline, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.caption, this.action});

  final String title;
  final String? caption;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              if (caption != null) ...[
                const SizedBox(height: 2),
                Text(caption!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

final class _PartyBalance {
  const _PartyBalance({
    required this.name,
    required this.cents,
    required this.count,
  });

  final String name;
  final int cents;
  final int count;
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
