import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/delete_account.dart';
import '../../application/usecases/merge_accounts.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/party.dart';
import '../../domain/theme/theme_tokens.dart';
import '../pages/account_detail_page.dart';
import '../pages/party_detail_page.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_visuals.dart';
import 'account_merge_dialog.dart';
import 'ledger_empty_state.dart';
import 'ledger_glass_card.dart';
import './ledger_list_tile.dart';
import 'ledger_dropdown.dart';
import './ledger_form_dialog.dart';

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
    this.contentTopInset = 0,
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

  /// 顶栏改为透明浮层后，首屏内容需要额外让出的高度。
  final double contentTopInset;
  final VoidCallback? onChanged;
  final VoidCallback? onImport;

  /// 首页工具栏启动的批量模式。
  final bool batchMode;
  final VoidCallback? onBatchExit;

  @override
  State<AccountsView> createState() => AccountsViewState();
}

class AccountsViewState extends State<AccountsView> {
  bool _busy = false;
  bool _batchBusy = false;
  String? _error;
  Set<String> _ignored = const {};
  Set<String> _batchSelected = {};

  /// 长按合并触发的专用选择态；区别于首页工具栏进入的通用批量模式。
  String? _mergeOriginId;

  @override
  void initState() {
    super.initState();
    _reloadIgnored();
  }

  @override
  void didUpdateWidget(covariant AccountsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.batchMode && oldWidget.batchMode) _batchSelected = {};
    // 合并结果落库后，来源账户已删除；退出专用选择态，避免留下失效候选。
    final originExists =
        _mergeOriginId == null ||
        widget.session.view.accounts.any(
          (account) => !account.deleted && account.id == _mergeOriginId,
        );
    if (_mergeOriginId != null && !originExists) {
      _mergeOriginId = null;
      _batchSelected = {};
    }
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
        // 只要还有其他账户就保留入口；进入选择态后再解释为什么不能合并。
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
        _startMergeSelection(account);
      case _AccountAction.ignore:
        await _setIgnored(account, ignored: true);
      case _AccountAction.delete:
        await _deleteAccount(account);
      case null:
        break;
    }
  }

  /// 托盘右侧主操作可以直接进入添加弹层。
  Future<void> addAccount() => _addAccount();

  Future<void> _addAccount() async {
    try {
      final input = await _showFundingAccountDialog();
      if (input == null || !mounted) return;
      await widget.claim(
        name: input.name,
        type: input.type,
        openingBalanceCents: input.openingBalanceCents,
      );
      if (!mounted) return;
      setState(() => _error = null);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已添加资金账户「${input.name}」')));
      _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '添加失败：$error');
    }
  }

  Future<({String name, AccountType type, int openingBalanceCents})?>
  _showFundingAccountDialog() async {
    final name = TextEditingController();
    final opening = TextEditingController(text: '0');
    var type = AccountType.bankCard;
    return showLedgerDialog<
      ({String name, AccountType type, int openingBalanceCents})
    >(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('添加资金账户'),
        confirmLabel: '添加',
        onConfirm: () {
          final accountName = name.text.trim();
          final money = Money.tryParse(opening.text);
          if (accountName.isEmpty || money == null) return;
          Navigator.of(dialogContext).pop((
            name: accountName,
            type: type,
            openingBalanceCents: money.cents,
          ));
        },
        child: StatefulBuilder(
          builder: (context, setDialogState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('funding-account-name'),
                controller: name,
                decoration: const InputDecoration(
                  labelText: '账户名称',
                  hintText: '例如 工商银行储蓄卡(5590)',
                ),
              ),
              TextField(
                key: const ValueKey('funding-account-opening'),
                controller: opening,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '当前余额',
                  prefixText: '¥ ',
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in const [
                    AccountType.bankCard,
                    AccountType.wechatWallet,
                    AccountType.alipayWallet,
                    AccountType.cash,
                    AccountType.savingsPouch,
                    AccountType.investment,
                  ])
                    ChoiceChip(
                      label: Text(accountTypeLabel(option)),
                      selected: type == option,
                      onSelected: (_) => setDialogState(() => type = option),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteAccount(Account account) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text('删除「${account.displayName}」？'),
        confirmLabel: '删除',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text(
          '只删除账户本身，不会删除流水。这些流水会保留在账本里并继续计入收支统计，'
          '只是账户不再出现在账户列表。删除后可以用同名账户重新添加。',
        ),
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

  /// 合并按账户大类分组：资产账户一组，负债 / 待还账户一组。
  bool? get _mergeLiability {
    final view = widget.session.view;
    if (_mergeOriginId != null) {
      return view.accounts
          .where((account) => account.id == _mergeOriginId)
          .firstOrNull
          ?.isLiability;
    }
    final firstId = _batchSelected.firstOrNull;
    return view.accounts
        .where((account) => account.id == firstId)
        .firstOrNull
        ?.isLiability;
  }

  bool _canMergeSelection() {
    final ids = _batchSelected
        .where(
          (id) => widget.session.view.accounts
              .where((account) => !account.deleted)
              .any((account) => account.id == id),
        )
        .toSet();
    if (ids.length < 2) return false;
    final liability = _mergeLiability;
    return liability != null &&
        ids.every(
          (id) => widget.session.view.accounts
              .where((account) => !account.deleted && account.id == id)
              .every((account) => account.isLiability == liability),
        );
  }

  void _startMergeSelection(Account account) {
    if (_busy) return;
    setState(() {
      _mergeOriginId = account.id;
      _batchSelected = {account.id};
    });
  }

  void _cancelMergeSelection() {
    setState(() {
      _mergeOriginId = null;
      _batchSelected = {};
    });
  }

  Future<void> _confirmMergeSelection() async {
    final ids = {..._batchSelected};
    if (ids.length < 2 || !_canMergeSelection()) return;
    final merged = await _mergeSelected(ids);
    if (!mounted || !merged) return;
    _cancelMergeSelection();
  }

  /// 打开合并弹层并执行结果；弹层取消时返回 false，让选择态保留给用户继续调整。
  Future<bool> _mergeSelected(Set<String> fromIds) async {
    final liveAccounts =
        widget.session.view.accounts
            .where(
              (account) => !account.deleted && fromIds.contains(account.id),
            )
            .toList()
          ..sort(_byName);
    if (liveAccounts.length < 2) return false;
    final choice = await showAccountMergeDialog(
      context,
      accounts: liveAccounts,
      initialFromIds: fromIds,
    );
    if (choice == null || !mounted) return false;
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
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已合并到「$targetName」')));
      await _reloadIgnored();
      _refresh();
      return true;
    } catch (error) {
      if (mounted) _error = '合并账户失败：$error';
      return false;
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

  Future<void> _openParty(String name, {required bool payable}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PartyDetailPage(
          session: widget.session,
          partyName: name,
          payable: payable,
          onChanged: _refresh,
        ),
      ),
    );
    if (mounted) _refresh();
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
      builder: (dialogContext) => LedgerFormDialog(
        title: Text('删除 ${ids.length} 个账户？'),
        confirmLabel: '删除',
        confirmKey: const ValueKey('account-batch-delete-confirm'),
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('只删除账户本身，不会删除流水。流水仍保留并继续计入收支统计。'),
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
    if (!_canMergeSelection() || _busy) return;
    final merged = await _mergeSelected({..._batchSelected});
    if (!mounted || !merged) return;
    setState(() => _batchSelected = {});
  }

  Widget _mergeSelectionBar() {
    final colors = Theme.of(context).colorScheme;
    final liability = _mergeLiability;
    final groupLabel = liability == null
        ? '同大类'
        : liability
        ? '待还'
        : '我的账户';
    final candidateCount = widget.session.view.accounts
        .where(
          (account) =>
              !account.deleted &&
              liability != null &&
              account.isLiability == liability,
        )
        .length;
    final hasOtherCandidate = candidateCount >= 2;
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: colors.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('account-merge-selection-cancel'),
                tooltip: '取消合并',
                onPressed: _batchBusy ? null : _cancelMergeSelection,
                icon: const Icon(Icons.close, size: 20),
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择合并账户',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      hasOtherCandidate
                          ? '已选 ${_batchSelected.length} 个「$groupLabel」'
                          : '没有其他同大类账户可合并',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: hasOtherCandidate
                            ? colors.onSurfaceVariant
                            : colors.error,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton(
                key: const ValueKey('account-merge-selection-confirm'),
                onPressed:
                    _batchSelected.length < 2 || _busy || !_canMergeSelection()
                    ? null
                    : _confirmMergeSelection,
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _batchBar() {
    final colors = Theme.of(context).colorScheme;
    final canMerge = _canMergeSelection();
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
              Flexible(
                child: Text(
                  '已选 ${_batchSelected.length} 个账户',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // 窄屏放不下所有操作时横向滚动，而不是溢出。
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    children: [
                      TextButton(
                        key: const ValueKey('account-batch-ignore'),
                        onPressed: _batchSelected.isEmpty || _batchBusy
                            ? null
                            : () => _batchIgnore({
                                ..._batchSelected,
                              }, ignored: true),
                        child: const Text('忽略'),
                      ),
                      TextButton(
                        key: const ValueKey('account-batch-restore'),
                        onPressed: _batchSelected.isEmpty || _batchBusy
                            ? null
                            : () => _batchIgnore({
                                ..._batchSelected,
                              }, ignored: false),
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
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    // 债权、负债账户仍在统一账户域中核算，但账户页只展示用户认得的
    // 资金账户。智能待收 / 待还计划在规划页呈现和操作。
    final accounts =
        view.accounts
            .where((account) => !account.deleted && !account.isLiability)
            .toList()
          ..sort(_byName);
    final unregistered = accounts
        .where((account) => !account.claimed && !_ignored.contains(account.id))
        .toList();
    final claimed = accounts.where((account) => account.claimed).toList();
    final mine = claimed.where((account) => !account.isLiability).toList();
    final ignored = accounts
        .where((account) => !account.claimed && _ignored.contains(account.id))
        .toList();
    final receivables = _partyBalances(view, payable: false);
    final payableParties = _partyBalances(view, payable: true);
    final hasEntries =
        accounts.isNotEmpty ||
        receivables.isNotEmpty ||
        payableParties.isNotEmpty;

    final listView = ListView(
      padding: EdgeInsets.fromLTRB(20, 12 + widget.contentTopInset, 20, 168),
      children: [
        if (widget.header != null) ...[
          widget.header!,
          const SizedBox(height: 4),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          _ErrorCard(message: _error!),
          const SizedBox(height: 4),
        ],
        if (!hasEntries)
          LedgerEmptyState(
            icon: Icons.account_balance_wallet_outlined,
            title: '还没有账户',
            message: '先导入账单，或添加一个待收对象 / 信贷账户。',
            actions: [
              if (widget.onImport != null)
                FilledButton.icon(
                  onPressed: widget.onImport,
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('导入账单'),
                ),
              OutlinedButton.icon(
                key: const ValueKey('accounts-add-entry'),
                onPressed: _addAccount,
                icon: const Icon(Icons.add),
                label: const Text('添加'),
              ),
            ],
          )
        else ...[
          if (unregistered.isNotEmpty)
            _section(
              title: '未注册账户',
              children: [
                for (final account in unregistered)
                  _accountRow(account, accountCount: accounts.length),
              ],
            ),
          if (mine.isNotEmpty)
            _section(
              title: '我的账户',
              children: [
                for (final account in mine)
                  _accountRow(account, accountCount: accounts.length),
              ],
            ),
          if (receivables.isNotEmpty)
            _section(
              title: '待收',
              note: '按预计可收回计入总资产',
              children: [
                for (final party in receivables)
                  _partyRow(party, payable: false),
              ],
            ),
          if (payableParties.isNotEmpty)
            _section(
              title: '待还',
              note: '计入总负债',
              children: [
                for (final party in payableParties)
                  _partyRow(party, payable: true),
              ],
            ),
          if (ignored.isNotEmpty)
            _section(
              title: '已忽略账户',
              children: [for (final account in ignored) _ignoredRow(account)],
            ),
          _addEntry(),
        ],
      ],
    );
    if (_mergeOriginId != null) {
      return Stack(
        children: [
          Positioned.fill(child: listView),
          Positioned(
            left: 0,
            right: 0,
            bottom: 96,
            child: _mergeSelectionBar(),
          ),
        ],
      );
    }
    if (!widget.batchMode) return listView;
    return Stack(
      children: [
        Positioned.fill(child: listView),
        Positioned(left: 0, right: 0, bottom: 96, child: _batchBar()),
      ],
    );
  }

  /// 列表最底部的添加入口只创建实际资金账户。
  Widget _addEntry() {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: _rowTile(
        key: const ValueKey('accounts-add-entry'),
        onTap: _busy ? null : _addAccount,
        leading: _iconTile(Icons.add),
        title: _rowTitle('添加账户'),
        subtitle: _rowSubtitle('银行卡、钱包或现金'),
        trailing: Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
      ),
    );
  }

  Widget _section({
    required String title,
    String? note,
    required List<Widget> children,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 28,
            child: Row(
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (note != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    note,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            children[i],
          ],
        ],
      ),
    );
  }

  /// 待收对象：先列出账本里登记过的对象（余额可能为 0），再把欠条里的
  /// 历史名称并进来，旧数据不迁移也能继续显示。
  List<_PartyBalance> _partyBalances(LedgerView view, {required bool payable}) {
    final byName = <String, _PartyBalance>{};
    // 已登记的对象即使没有欠条也保留；待收对象与待还对象各查各的。
    final kind = payable ? PartyKind.payable : PartyKind.receivable;
    for (final party in view.parties.parties) {
      if (party.archived) continue;
      if (party.kind != kind) continue;
      byName[party.name] = _PartyBalance(name: party.name, cents: 0);
    }
    for (final borrow in view.borrows) {
      if (borrow.isSettled ||
          borrow.cancelled ||
          borrow.outstandingCents <= 0) {
        continue;
      }
      final raw = borrow.externalParty?.trim() ?? '';
      final name = raw.isEmpty ? '外部' : raw;
      if (payable) {
        if (!borrow.isPayable) continue;
      } else {
        // 待收对象只承载对外应收；账户间往来与历史借记不走这里。
        if (!borrow.isExternalReceivable) continue;
      }
      final current = byName[name];
      // 已登记对象即使没有欠条也保留；欠条里的名称按金额汇总。
      byName[name] = _PartyBalance(
        name: name,
        cents:
            (current?.cents ?? 0) +
            (payable ? borrow.outstandingCents : borrow.recoverableCents),
        note: current?.note ?? '',
      );
    }
    final list = byName.values.toList()
      ..sort((a, b) {
        final byAmount = b.cents.compareTo(a.cents);
        return byAmount != 0 ? byAmount : a.name.compareTo(b.name);
      });
    return list;
  }

  Widget _partyRow(_PartyBalance party, {required bool payable}) {
    final colors = Theme.of(context).colorScheme;
    return _rowTile(
      key: ValueKey('party-row-${party.name}'),
      // 待收 / 待还对象都有自己的详情页与流水。
      onTap: () => _openParty(party.name, payable: payable),
      leading: _iconTile(
        payable ? Icons.receipt_long_outlined : Icons.badge_outlined,
      ),
      title: _rowTitle(party.name),
      subtitle: party.note.isEmpty ? null : _rowSubtitle(party.note),
      trailing: _rowAmount('¥ ${Money(party.cents)}', color: colors.onSurface),
    );
  }

  int _byName(Account a, Account b) => a.displayName.compareTo(b.displayName);

  /// 账户、往来与忽略账户共用同一套行距、图标尺寸和标题层级。
  Widget _rowTile({
    Key? key,
    Widget? leading,
    required Widget title,
    Widget? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    void Function(Offset?)? onLongPressAt,
  }) {
    return LedgerListTile(
      kind: ThemeComponentKind.accountRow,
      key: key,
      onTap: onTap,
      onLongPressAt: onLongPressAt,
      visualDensity: VisualDensity.standard,
      minVerticalPadding: 10,
      // 行内左右留白与上下一致（10），图标和金额不再贴着行边缘。
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      horizontalTitleGap: 14,
      minLeadingWidth: 38,
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
    );
  }

  TextStyle _rowTitleStyle() => TextStyle(
    fontSize: context.ledgerType(15),
    fontWeight: FontWeight.w500,
    color: Theme.of(context).colorScheme.onSurface,
  );

  TextStyle? _rowSubtitleStyle() {
    final theme = Theme.of(context);
    return theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
  }

  Widget _rowTitle(String text) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: _rowTitleStyle(),
  );

  Widget _rowSubtitle(String text) => Text(text, style: _rowSubtitleStyle());

  Widget _rowAmount(String text, {required Color color}) => Text(
    text,
    style: ledgerMoneyStyle(
      context,
      size: 15,
      color: color,
      weight: FontWeight.w600,
    ),
  );

  /// 与流水行一致的 38×38 中性图标块；不再给每一行铺一张卡片。
  Widget _iconTile(IconData icon, {bool muted = false}) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: context.ledgerShapes.circular(11),
      ),
      child: Icon(
        icon,
        size: 20,
        color: muted
            ? colors.onSurfaceVariant.withValues(alpha: 0.7)
            : colors.onSurfaceVariant,
      ),
    );
  }

  bool _isMergeSelectable(Account account) {
    final liability = _mergeLiability;
    return liability != null && account.isLiability == liability;
  }

  Widget _batchLeading(Account account) {
    final mergeSelectable = _isMergeSelectable(account);
    return Checkbox(
      key: ValueKey('account-batch-select-${account.id}'),
      value: _batchSelected.contains(account.id),
      onChanged: mergeSelectable ? (_) => _toggleBatch(account.id) : null,
    );
  }

  Widget _accountRow(Account account, {required int accountCount}) {
    final view = widget.session.view;
    final position = view.borrowPositionsCents[account.id] ?? 0;
    final balance = view.balancesCents[account.id] ?? 0;
    final pending = accountPendingText(position);
    final colors = Theme.of(context).colorScheme;

    return _rowTile(
      key: ValueKey('account-row-${account.id}'),
      onTap: _mergeOriginId != null
          ? (_isMergeSelectable(account)
                ? () => _toggleBatch(account.id)
                : null)
          : widget.batchMode
          ? () => _toggleBatch(account.id)
          : () => _openDetail(account),
      onLongPressAt: _mergeOriginId == null && !widget.batchMode
          ? (pressPosition) => _showAccountActionMenu(
              account,
              accountCount: accountCount,
              globalPosition: pressPosition,
            )
          : null,
      leading: _mergeOriginId != null || widget.batchMode
          ? _batchLeading(account)
          : _iconTile(accountIconOf(account.type)),
      title: _rowTitle(account.displayName),
      subtitle: pending == null ? null : _rowSubtitle(pending),
      trailing: _rowAmount(
        accountBalanceText(account, balance),
        color: account.isLiability ? colors.error : colors.onSurface,
      ),
    );
  }

  Widget _ignoredRow(Account account) {
    final colors = Theme.of(context).colorScheme;
    return _rowTile(
      onTap: _mergeOriginId != null
          ? null
          : widget.batchMode
          ? () => _toggleBatch(account.id)
          : () => _openDetail(account),
      leading: _mergeOriginId != null || widget.batchMode
          ? _batchLeading(account)
          : _iconTile(accountIconOf(account.type), muted: true),
      title: _rowTitle(account.displayName),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: _busy
                ? null
                : () => _setIgnored(account, ignored: false),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('恢复'),
          ),
          IconButton(
            tooltip: '删除「${account.displayName}」',
            onPressed: _busy ? null : () => _deleteAccount(account),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            icon: Icon(Icons.delete_outline, size: 20, color: colors.error),
          ),
        ],
      ),
    );
  }
}

final class _PartyBalance {
  const _PartyBalance({
    required this.name,
    required this.cents,
    this.note = '',
  });

  final String name;
  final int cents;
  final String note;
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
