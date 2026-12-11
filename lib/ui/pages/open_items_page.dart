import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/advances.dart';
import '../../domain/model/draft.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/planning.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../advance_labels.dart';
import '../widgets/account_visuals.dart';
import '../widgets/add_open_item_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../theme/page_themes.dart';
import '../widgets/planning_entry_dialog.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/tab_swipe_physics.dart';

/// 往来：待收（应收）与待还（应付）。
/// 待收的对外往来可以多选批量收回或结束；待还展示信贷负债与账户间待归还。
final class OpenItemsPage extends StatefulWidget {
  const OpenItemsPage({
    super.key,
    required this.session,
    this.onOpenBorrow,
    this.onOpenAccount,
    this.onChanged,
    this.initialTab = 0,
  });

  final LedgerSession session;
  final Future<void> Function(Borrow borrow)? onOpenBorrow;
  final Future<void> Function(Account account)? onOpenAccount;
  final VoidCallback? onChanged;

  /// 0 是待收，1 是待还。首页点「待还」时直接落在第二页。
  final int initialTab;

  @override
  State<OpenItemsPage> createState() => _OpenItemsPageState();
}

class _OpenItemsPageState extends State<OpenItemsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final Set<String> _selected = {};
  bool _busy = false;

  AdvanceUseCase get _advances => AdvanceUseCase(session: widget.session);

  PlanningUseCase get _planning => PlanningUseCase(session: widget.session);

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<Borrow> get _pending {
    final list = widget.session.view.borrows
        .where(
          (borrow) =>
              !borrow.isSettled &&
              !borrow.cancelled &&
              borrow.outstandingCents > 0,
        )
        .toList();
    list.sort((a, b) {
      final aExternal = a.toAccountId == null ? 0 : 1;
      final bExternal = b.toAccountId == null ? 0 : 1;
      if (aExternal != bExternal) return aExternal.compareTo(bExternal);
      final aDue = a.dueAt;
      final bDue = b.dueAt;
      if (aDue != null && bDue != null) {
        final byDue = aDue.compareTo(bDue);
        if (byDue != 0) return byDue;
      } else if (aDue != null) {
        return -1;
      } else if (bDue != null) {
        return 1;
      }
      return b.borrowedAt.compareTo(a.borrowedAt);
    });
    return list;
  }

  List<Borrow> get _external =>
      _pending.where((borrow) => borrow.isExternalReceivable).toList();

  List<Borrow> get _externalPayables =>
      _pending.where((borrow) => borrow.isPayable).toList();

  List<Borrow> get _internal =>
      _pending.where((borrow) => borrow.isInternal).toList();

  List<Account> get _creditAccounts {
    final balances = widget.session.view.balancesCents;
    return widget.session.view.accounts
        .where(
          (account) =>
              !account.deleted &&
              account.isLiability &&
              (balances[account.id] ?? 0) < 0,
        )
        .toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
  }

  int get _externalTotal =>
      _external.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  int get _internalTotal =>
      _internal.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  int get _externalPayableTotal =>
      _externalPayables.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  int get _creditTotal => _creditAccounts
      .where((account) => account.claimed)
      .fold(
        0,
        (sum, account) =>
            sum - (widget.session.view.balancesCents[account.id] ?? 0),
      );

  int get _unclaimedCreditTotal => _creditAccounts
      .where((account) => !account.claimed)
      .fold(
        0,
        (sum, account) =>
            sum - (widget.session.view.balancesCents[account.id] ?? 0),
      );

  int get _selectedTotal => _external
      .where((borrow) => _selected.contains(borrow.id))
      .fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _toggle(Borrow borrow, bool? value) {
    setState(() {
      if (value == true) {
        _selected.add(borrow.id);
      } else {
        _selected.remove(borrow.id);
      }
    });
  }

  void _toggleAll() {
    setState(() {
      final ids = _external.map((borrow) => borrow.id).toSet();
      if (_selected.containsAll(ids)) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(ids);
      }
    });
  }

  Future<void> _settleSelected() async {
    final targets = _selectedBorrows();
    if (targets.isEmpty || _busy) return;
    final total = _selectedTotal;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('批量记收回？'),
        content: Text(
          '${targets.length} 笔共 ¥ ${Money(total)}，按每笔未收金额记收回；收回不计收入。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('记收回'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _advances.settleAll(targets.map((borrow) => borrow.id)),
      '已收回 ${targets.length} 笔',
    );
  }

  Future<void> _closeSelected() async {
    final targets = _selectedBorrows();
    if (targets.isEmpty || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('结束这 ${targets.length} 笔待收？'),
        content: const Text('没收回的直接撤销垫付；部分收回的，剩余部分转为个人支出。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('继续等'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('结束'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _advances.closeAll(targets.map((borrow) => borrow.id)),
      '已结束 ${targets.length} 笔待收',
    );
  }

  List<Borrow> _selectedBorrows() => [
    for (final borrow in _external)
      if (_selected.contains(borrow.id)) borrow,
  ];

  Future<void> _addOpenItem() async {
    final kind = _tabs.index == 0
        ? OpenItemKind.receivable
        : OpenItemKind.payable;
    final input = await showAddOpenItemDialog(
      context,
      kind: kind,
      view: widget.session.view,
      now: widget.session.now,
    );
    if (input == null || !mounted) return;

    setState(() => _busy = true);
    try {
      if (input.partyIsNew) {
        try {
          await PartyUseCase(session: widget.session).add(input.party);
        } catch (_) {
          // 同名对象已经存在时不用再写一次。
        }
      }
      final advances = _advances;
      final accountId = input.accountId;
      if (kind == OpenItemKind.receivable) {
        await advances.createReceivable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: accountId,
        );
      } else {
        await advances.createPayable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: accountId,
        );
      }
      if (!mounted) return;
      widget.onChanged?.call();
      setState(() {});
      _message(kind == OpenItemKind.receivable ? '已添加待收' : '已添加待还');
    } catch (error) {
      if (mounted) _message('添加失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settleBorrow(Borrow borrow) async {
    if (_busy) return;
    final payable = borrow.isPayable;
    final amount = await showDialog<int>(
      context: context,
      builder: (_) => _SettleOpenItemDialog(borrow: borrow),
    );
    if (amount == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await _advances.settle(borrowId: borrow.id, amountCents: amount);
      if (!mounted) return;
      widget.onChanged?.call();
      setState(() {});
      _message(payable ? '已记还款' : '已记收回');
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<int> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      final count = await action();
      if (!mounted) return;
      setState(_selected.clear);
      widget.onChanged?.call();
      if (count > 0) _message(success);
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final external = _external;
    final allSelected =
        external.isNotEmpty &&
        _selected.containsAll(external.map((borrow) => borrow.id));

    return Scaffold(
      key: const ValueKey('open-items-page'),
      appBar: LedgerAppBar(
        title: const Text('往来'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '待收'),
            Tab(text: '待还'),
          ],
        ),
        actions: [
          if (_tabs.index == 0 && external.isNotEmpty)
            IconButton(
              key: const ValueKey('receivables-select-all'),
              tooltip: allSelected ? '取消全选' : '全选对外待收',
              onPressed: _busy ? null : _toggleAll,
              icon: Icon(
                allSelected
                    ? Icons.deselect_outlined
                    : Icons.checklist_outlined,
              ),
            ),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        physics: ledgerTabSwipePhysics,
        children: [
          _receivablesTab(context, theme),
          _payablesTab(context, theme),
        ],
      ),
      floatingActionButton: _selected.isNotEmpty && _tabs.index == 0
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('open-items-add'),
              onPressed: _busy ? null : _addOpenItem,
              icon: const Icon(Icons.add),
              label: Text(_tabs.index == 0 ? '添加待收' : '添加待还'),
            ),
      bottomNavigationBar: _tabs.index != 0 || _selected.isEmpty
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: LedgerGlassCard(
                  key: const ValueKey('receivables-actions'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 10, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '已选 ${_selected.length} 笔 · ¥ ${Money(_selectedTotal)}',
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => setState(_selected.clear),
                              child: const Text('取消'),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              key: const ValueKey('receivables-close'),
                              onPressed: _busy ? null : _closeSelected,
                              child: const Text('结束'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              key: const ValueKey('receivables-settle'),
                              onPressed: _busy ? null : _settleSelected,
                              child: const Text('记收回'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _receivablesTab(BuildContext context, ThemeData theme) {
    final pending = _pending;
    final external = _external;
    final internal = _internal;
    final accountNames = _accountNames();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
      children: [
        LedgerGlassCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('待收合计', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(
                  '¥ ${Money(_externalTotal)}',
                  key: const ValueKey('receivables-total'),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _externalTotal == 0 ? '没有对外垫付或借出' : '对外垫付 / 借出，未计入总资产',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_internalTotal > 0) ...[
                  const SizedBox(height: 10),
                  Text(
                    '另有内部待补回 ¥ ${Money(_internalTotal)} · 账户间往来，合并后抵消',
                    key: const ValueKey('receivables-internal-total'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (pending.isEmpty) _emptyState(theme, '没有待收款项'),
        if (external.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '对外待收', external.length),
          for (final borrow in external)
            _borrowTile(theme, borrow, accountNames, selectable: true),
        ],
        if (internal.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '账户间待补回', internal.length),
          for (final borrow in internal)
            _borrowTile(theme, borrow, accountNames, selectable: false),
          _note(theme, '内部往来只影响单个账户的现金流，合并看净资产时相互抵消；补回请在账户页用资金转移。'),
        ],
      ],
    );
  }

  Widget _payablesTab(BuildContext context, ThemeData theme) {
    final creditAccounts = _creditAccounts;
    final external = _externalPayables;
    final internal = _internal;
    final accountNames = _accountNames();
    final total = _creditTotal + _externalPayableTotal;
    final empty =
        creditAccounts.isEmpty && external.isEmpty && internal.isEmpty;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        LedgerGlassCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('待还合计', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(
                  '¥ ${Money(total)}',
                  key: const ValueKey('payables-total'),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  total == 0 ? '没有待还款项' : '账户欠款与对外借入，不计入总资产',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_internalTotal > 0) ...[
                  const SizedBox(height: 10),
                  Text(
                    '另有账户间待归还 ¥ ${Money(_internalTotal)} · 与待收成对，不计入净资产',
                    key: const ValueKey('payables-internal-total'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (_unclaimedCreditTotal > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    '另有未注册负债 ¥ ${Money(_unclaimedCreditTotal)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (empty) _emptyState(theme, '没有待还款项'),
        if (creditAccounts.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '账户欠款', creditAccounts.length),
          for (final account in creditAccounts) _creditTile(theme, account),
        ],
        if (external.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '对外待还', external.length),
          for (final borrow in external)
            _payableTile(theme, borrow, accountNames),
        ],
        if (internal.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '账户间待归还', internal.length),
          for (final borrow in internal)
            _payableTile(theme, borrow, accountNames),
          _note(theme, '同一笔内部往来会同时出现在待收和待还；合并看净资产时相互抵消。'),
        ],
      ],
    );
  }

  Widget _creditTile(ThemeData theme, Account account) {
    final owed = -(widget.session.view.balancesCents[account.id] ?? 0);
    final details = [
      accountTypeLabel(account.type),
      if (!account.claimed) '未注册',
      '不计入总资产',
    ];
    return Card(
      key: ValueKey('payable-account-${account.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: LedgerListTile(
        leading: Icon(accountIconOf(account.type)),
        title: Text(account.displayName),
        subtitle: Text(details.join(' · ')),
        trailing: Text(
          '¥ ${Money(owed)}',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        onTap: widget.onOpenAccount == null
            ? null
            : () async {
                await widget.onOpenAccount!(account);
                if (mounted) setState(() {});
              },
      ),
    );
  }

  Widget _payableTile(
    ThemeData theme,
    Borrow borrow,
    Map<String, String> accountNames,
  ) {
    final fromId = borrow.fromAccountId;
    final toId = borrow.toAccountId;
    final party = borrow.externalParty?.trim();
    final origin = _originOf(borrow);
    final external = borrow.isPayable;

    final title = external
        ? '借入 · ${party?.isNotEmpty == true ? party : '外部'}'
        : '内部待归还 · '
              '${toId == null ? '其他账户' : (accountNames[toId] ?? toId)} → '
              '${fromId == null ? '其他账户' : (accountNames[fromId] ?? fromId)}';
    final accountNote = external
        ? (toId == null ? '只记欠条，未指定账户' : '已到账 ${accountNames[toId] ?? toId}')
        : '应还给 ${fromId == null ? '对方' : (accountNames[fromId] ?? fromId)}';
    final details = [
      advanceStateLabel(borrow.advanceKind, borrow.state),
      if (borrow.dueAt != null) '约定 ${_dateText(borrow.dueAt!)}',
      if (borrow.reason.trim().isNotEmpty) borrow.reason,
      if (origin != null) '来源 ${origin.displayTitle}',
      accountNote,
      if (_planSummaryLine(borrow) != null) _planSummaryLine(borrow)!,
    ];
    return Card(
      key: ValueKey('payable-borrow-${borrow.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: LedgerListTile(
        leading: Icon(external ? Icons.call_received : Icons.swap_horiz),
        title: Text(title),
        subtitle: Text(details.join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '¥ ${Money(borrow.outstandingCents)}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (external)
              IconButton(
                key: ValueKey('payable-settle-${borrow.id}'),
                tooltip: '记还款',
                onPressed: _busy ? null : () => _settleBorrow(borrow),
                icon: const Icon(Icons.payments_outlined, size: 20),
              ),
            if (external)
              LedgerPopupMenu<String>(
                key: ValueKey('payable-plan-${borrow.id}'),
                tooltip: '归还计划',
                enabled: !_busy,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'once', child: Text('记一笔计划归还')),
                  PopupMenuItem(value: 'installments', child: Text('设分期计划')),
                ],
                onSelected: (value) =>
                    _openPlanEntry(borrow, repeat: value == 'installments'),
                icon: const Icon(Icons.event_repeat, size: 20),
              ),
            if (!external)
              IconButton(
                key: ValueKey('internal-repay-${borrow.id}'),
                tooltip: '记补回',
                onPressed: _busy ? null : () => _repayInternal(borrow),
                icon: const Icon(Icons.event_repeat, size: 20),
              ),
          ],
        ),
        onTap: external
            ? (_busy ? null : () => _settleBorrow(borrow))
            : widget.onOpenBorrow == null
            ? null
            : () async {
                await widget.onOpenBorrow!(borrow);
                if (!mounted) return;
                setState(() => _selected.remove(borrow.id));
              },
      ),
    );
  }

  Widget _borrowTile(
    ThemeData theme,
    Borrow borrow,
    Map<String, String> accountNames, {
    required bool selectable,
  }) {
    final origin = _originOf(borrow);
    final counterparty = borrow.externalParty?.trim();
    final fromId = borrow.fromAccountId;
    final from = fromId == null ? null : (accountNames[fromId] ?? fromId);
    final toId = borrow.toAccountId;
    final to = toId == null ? null : (accountNames[toId] ?? toId);
    final title = borrow.isInternal
        ? '内部补回 · ${from ?? '账户'} → ${to ?? '其他账户'}'
        : borrow.isReimbursement
        ? '报销垫付 · ${(counterparty?.isNotEmpty ?? false) ? counterparty! : '外部'}'
        : '借出 · ${(counterparty?.isNotEmpty ?? false) ? counterparty! : '外部'}';
    final details = [
      advanceStateLabel(borrow.advanceKind, borrow.state),
      if (borrow.dueAt != null) '约定 ${_dateText(borrow.dueAt!)}',
      if (borrow.reason.trim().isNotEmpty) borrow.reason,
      if (origin != null) '来源 ${origin.displayTitle}',
      if (!borrow.isInternal && fromId == null) '只记欠条，未指定账户',
      if (_planSummaryLine(borrow) != null) _planSummaryLine(borrow)!,
    ];
    final selected = _selected.contains(borrow.id);
    final openable = !borrow.isInternal && origin == null
        ? false
        : widget.onOpenBorrow != null;

    return Card(
      key: ValueKey('receivable-${borrow.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: LedgerListTile(
        contentPadding: const EdgeInsets.fromLTRB(4, 2, 14, 2),
        leading: selectable
            ? Checkbox(
                key: ValueKey('receivable-select-${borrow.id}'),
                value: selected,
                onChanged: _busy ? null : (value) => _toggle(borrow, value),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(
                  Icons.swap_horiz,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
        title: Text(title),
        subtitle: Text(details.join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '¥ ${Money(borrow.outstandingCents)}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (!borrow.isInternal)
              IconButton(
                key: ValueKey('receivable-settle-${borrow.id}'),
                tooltip: '记收回',
                onPressed: _busy ? null : () => _settleBorrow(borrow),
                icon: const Icon(Icons.payments_outlined, size: 20),
              ),
            if (!borrow.isInternal)
              LedgerPopupMenu<String>(
                key: ValueKey('receivable-plan-${borrow.id}'),
                tooltip: '归还计划',
                enabled: !_busy,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'once', child: Text('记一笔计划归还')),
                  PopupMenuItem(value: 'installments', child: Text('设分期计划')),
                ],
                onSelected: (value) =>
                    _openPlanEntry(borrow, repeat: value == 'installments'),
                icon: const Icon(Icons.event_repeat, size: 20),
              ),
          ],
        ),
        onTap: _busy
            ? null
            : openable
            ? () async {
                await widget.onOpenBorrow!(borrow);
                if (!mounted) return;
                setState(() => _selected.remove(borrow.id));
              }
            : borrow.isInternal
            ? null
            : () => _settleBorrow(borrow),
      ),
    );
  }

  /// 欠条行上的归还计划摘要，比如「下一期 1月15日 · 还剩 58 期」。
  /// 内部欠条没有归还计划（补回走资金转移，见后续阶段），返回空。
  String? _planSummaryLine(Borrow borrow) {
    if (borrow.isInternal) return null;
    return _planSummaryOf(borrow);
  }

  String? _planSummaryOf(Borrow borrow) {
    final summary = widget.session.planning.borrowPlanSummary(
      borrow.id,
      borrows: widget.session.view.borrows,
    );
    if (summary == null || summary.openCount == 0) return null;
    final next = summary.nextFirstDay;
    return [
      if (next != null) '下一期 ${_dateText(next)}',
      '还剩 ${summary.openCount} 期',
      '合计 ¥ ${Money(summary.remainingCents)}',
      if (summary.principalCents != summary.remainingCents)
        '每期冲本金 ¥ ${Money(summary.principalCents ~/ summary.openCount)}',
      if (summary.inconsistent)
        '计划合计与未结 ¥ ${Money(summary.borrowOutstandingCents)} 不一致',
    ].join(' · ');
  }

  /// 记一笔计划归还 / 设分期计划：入口预设欠条，方向跟着欠条走。
  Future<void> _openPlanEntry(Borrow borrow, {required bool repeat}) async {
    final party = borrow.externalParty?.trim();
    final input = await showPlanningEntryDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      initialAdvanceId: borrow.id,
      initialTitle:
          party != null && party.isNotEmpty ? party : '归还欠款',
      initialAmountCents: borrow.outstandingCents,
      initialRepeat: repeat,
    );
    if (input == null) return;
    try {
      if (input.repeat) {
        await _planning.createRecurring(
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          firstDueAt: input.firstDueAt,
          recurrence: input.recurrence,
          endDate: input.endDate,
          windowDays: input.windowDays,
          accountId: input.accountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
        );
      } else {
        await _planning.addFutureFlow(
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          expectedAt: input.firstDueAt,
          windowDays: input.windowDays,
          accountId: input.accountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
        );
      }
      if (mounted) setState(() {});
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  /// 账户间欠条记补回：候选是欠条待收回那一侧、还没挂别的往来的
  /// 入账转移腿。候选只建议，不自动应用；关联后欠条按关联金额减少。
  Future<void> _repayInternal(Borrow borrow) async {
    final recentLimit = widget.session.now.subtract(const Duration(days: 90));
    final candidates =
        widget.session.view.txns
            .where(
              (txn) =>
                  txn.isEffective &&
                  txn.direction == Direction.inflow &&
                  txn.flow == FlowKind.transfer &&
                  txn.accountId == borrow.fromAccountId &&
                  txn.advanceId == null &&
                  txn.occurredAt.isAfter(recentLimit),
            )
            .toList()
          ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('没有可关联的补回流水，先记一笔转到待收回账户的资金转移')),
        );
      return;
    }
    final accountNames = _accountNames();
    final picked = await showLedgerModalBottomSheet<Txn>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('记补回', style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                '选一条转回 '
                '${accountNames[borrow.fromAccountId] ?? borrow.fromAccountId} '
                '的资金转移，关联后欠条按补回金额减少。',
                style: Theme.of(sheetContext).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final txn = candidates[index];
                    final repayCents = txn.amountCents > borrow.outstandingCents
                        ? borrow.outstandingCents
                        : txn.amountCents;
                    return ListTile(
                      key: ValueKey('internal-repay-candidate-${txn.id}'),
                      title: Text(
                        '${Money(txn.amountCents)}'
                        '${repayCents == txn.amountCents ? '' : '（按未结补 ${Money(repayCents)}）'}',
                      ),
                      subtitle: Text(
                        [
                          _dateText(txn.occurredAt),
                          accountNames[txn.accountId] ??
                              txn.accountId.replaceFirst('acct:', ''),
                          if (txn.counterparty.trim().isNotEmpty)
                            txn.counterparty.trim(),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(txn),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || _busy) return;
    setState(() => _busy = true);
    try {
      final repayCents = picked.amountCents > borrow.outstandingCents
          ? borrow.outstandingCents
          : picked.amountCents;
      await _advances.settle(
        borrowId: borrow.id,
        amountCents: repayCents,
        txnId: picked.id,
      );
      if (mounted) setState(() {});
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('记补回失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Txn? _originOf(Borrow borrow) => widget.session.view.txns
      .where(
        (txn) =>
            txn.advanceId == borrow.id && txn.advanceRole == AdvanceRole.origin,
      )
      .firstOrNull;

  Map<String, String> _accountNames() => {
    for (final account in widget.session.view.accounts)
      account.id: account.displayName,
  };

  Widget _sectionHeader(ThemeData theme, String title, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Row(
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(width: 8),
          Text(
            '$count 笔',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 48),
      child: Column(
        children: [
          Icon(Icons.task_alt, size: 48, color: theme.colorScheme.outline),
          const SizedBox(height: 12),
          Text(
            text,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

String _dateText(DateTime at) => '${at.month}月${at.day}日';

class _SettleOpenItemDialog extends StatefulWidget {
  const _SettleOpenItemDialog({required this.borrow});

  final Borrow borrow;

  @override
  State<_SettleOpenItemDialog> createState() => _SettleOpenItemDialogState();
}

class _SettleOpenItemDialogState extends State<_SettleOpenItemDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: Money(widget.borrow.outstandingCents).toString(),
  );

  bool get _payable => widget.borrow.isPayable;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final money = Money.tryParse(_controller.text);
    if (money == null || money.cents <= 0) return;
    Navigator.of(context).pop(money.cents);
  }

  @override
  Widget build(BuildContext context) {
    final borrow = widget.borrow;
    final party = borrow.externalParty?.trim() ?? '';
    return AlertDialog(
      title: Text(_payable ? '记还款' : '记收回'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${party.isEmpty ? '对方' : party} · 未结 ¥ ${Money(borrow.outstandingCents)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _payable ? '还款金额（元）' : '收回金额（元）',
              prefixText: '¥ ',
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(_payable ? '记还款' : '记收回')),
      ],
    );
  }
}
