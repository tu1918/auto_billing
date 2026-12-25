import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/advances.dart';
import '../../domain/model/draft.dart';
import '../../application/usecases/parties.dart';
import '../../core/money.dart';
import '../../domain/derive_party_positions.dart';
import '../../domain/model/ledger_view.dart';
import '../advance_labels.dart';
import '../widgets/account_visuals.dart';
import '../widgets/add_open_item_dialog.dart';
import '../widgets/advance_budget_picker.dart';
import '../widgets/ledger_glass_card.dart';
import 'party_detail_page.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../theme/page_themes.dart';
import '../widgets/settle_open_item_dialog.dart';
import '../widgets/tab_swipe_physics.dart';
import '../widgets/ledger_form_dialog.dart';

/// 往来：待收（应收）与待还（应付）。
///
/// 对外往来按对象聚合：一个对象只显示一条净头寸，方向由净金额正负
/// 决定，两清的对象单独放在「无债」一页。待收侧仍可多选批量收回或
/// 结束；待还展示信贷负债与账户间待归还。
final class OpenItemsPage extends StatefulWidget {
  const OpenItemsPage({
    super.key,
    required this.session,
    this.accountTrackingEnabled = true,
    this.onOpenBorrow,
    this.onOpenAccount,
    this.onChanged,
    this.initialTab = 0,
  });

  final LedgerSession session;
  final bool accountTrackingEnabled;
  final Future<void> Function(Borrow borrow)? onOpenBorrow;
  final Future<void> Function(Account account)? onOpenAccount;
  final VoidCallback? onChanged;

  /// 0 是待收，1 是待还，2 是无债。首页点「待还」时直接落在第二页。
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

  bool get _trackingAccounts =>
      widget.accountTrackingEnabled &&
      widget.session.config.accountTrackingEnabled;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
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
              borrow.outstandingCents > 0 &&
              (_trackingAccounts || !borrow.isInternal),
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

  /// 按对象聚合的净头寸；同名待收待还合并成一条。
  List<PartyPosition> get _positions =>
      derivePartyPositions(widget.session.view);

  List<PartyPosition> get _receivableParties => [
    for (final position in _positions)
      if (position.direction == PartyDirection.receivable) position,
  ];

  List<PartyPosition> get _payableParties => [
    for (final position in _positions)
      if (position.direction == PartyDirection.payable) position,
  ];

  List<PartyPosition> get _settledParties => [
    for (final position in _positions)
      if (position.direction == PartyDirection.settled) position,
  ];

  List<Borrow> get _externalPayables =>
      _pending.where((borrow) => borrow.isPayable).toList();

  List<Borrow> get _internal =>
      _pending.where((borrow) => borrow.isInternal).toList();

  List<Account> get _creditAccounts {
    if (!_trackingAccounts) return const [];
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

  int get _externalRecoverable =>
      _external.fold(0, (sum, borrow) => sum + borrow.recoverableCents);

  int get _externalLoss => _externalTotal - _externalRecoverable;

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

  /// 已选对象名下待收欠条的名义金额合计。
  int get _selectedTotal => _receivableParties
      .where((position) => _selected.contains(position.name))
      .fold(0, (sum, position) => sum + position.receivableCents);

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _toggle(PartyPosition position, bool? value) {
    setState(() {
      if (value == true) {
        _selected.add(position.name);
      } else {
        _selected.remove(position.name);
      }
    });
  }

  void _toggleAll() {
    setState(() {
      final names = _receivableParties.map((position) => position.name).toSet();
      if (_selected.containsAll(names)) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(names);
      }
    });
  }

  Future<void> _settleSelected() async {
    final targets = _selectedBorrows();
    if (targets.isEmpty || _busy) return;
    final total = _selectedTotal;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('批量记收回？'),
        confirmLabel: '记收回',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: Text(
          '${_selected.length} 个对象共 ${targets.length} 笔 ¥ ${Money(total)}，'
          '按每笔未收金额记收回；收回不计收入。',
        ),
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
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text('结束这 ${_selected.length} 个对象的待收？'),
        confirmLabel: '结束',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        cancelLabel: '继续等',
        child: const Text('没收回的直接撤销垫付；部分收回的，剩余部分转为个人支出。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _advances.closeAll(targets.map((borrow) => borrow.id)),
      '已结束 ${targets.length} 笔待收',
    );
  }

  /// 已选对象名下的全部未结待收欠条；批量收回 / 结束按笔执行。
  List<Borrow> _selectedBorrows() => [
    for (final position in _receivableParties)
      if (_selected.contains(position.name)) ...position.receivableBorrows,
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
      budgetOptions: advanceBudgetOptions(widget.session),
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
          settleToOrigin: input.settleToOrigin,
          budgetId: input.budgetId,
        );
      } else {
        await advances.createPayable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: accountId,
          settleToOrigin: input.settleToOrigin,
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
    final input = await showSettleOpenItemDialog(
      context,
      borrow: borrow,
      view: widget.session.view,
    );
    if (input == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await _advances.settle(
        borrowId: borrow.id,
        amountCents: input.amountCents,
        txnId: input.txnId,
      );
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

  Future<void> _showBorrowActions(Borrow borrow) async {
    await showLedgerModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  borrow.isPayable
                      ? '待还'
                      : borrow.isInternal
                      ? '待补回'
                      : '待收',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                subtitle: Text('未结 ¥ ${Money(borrow.outstandingCents)}'),
              ),
              if (!borrow.isInternal) ...[
                ListTile(
                  key: const ValueKey('open-item-action-settle'),
                  leading: const Icon(Icons.payments_outlined),
                  title: Text(borrow.isPayable ? '记还款' : '记收回'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _settleBorrow(borrow);
                  },
                ),
              ] else
                ListTile(
                  key: const ValueKey('open-item-action-repay-internal'),
                  leading: const Icon(Icons.swap_horiz_rounded),
                  title: const Text('记补回'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _repayInternal(borrow);
                  },
                ),
            ],
          ),
        ),
      ),
    );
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
    final receivableParties = _receivableParties;
    final allSelected =
        receivableParties.isNotEmpty &&
        _selected.containsAll(
          receivableParties.map((position) => position.name),
        );

    return Scaffold(
      key: const ValueKey('open-items-page'),
      appBar: LedgerAppBar(
        title: const Text('往来'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '待收'),
            Tab(text: '待还'),
            Tab(text: '无债'),
          ],
        ),
        actions: [
          if (_tabs.index == 0 && receivableParties.isNotEmpty)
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
          _settledTab(context, theme),
        ],
      ),
      floatingActionButton:
          _tabs.index == 2 || (_selected.isNotEmpty && _tabs.index == 0)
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
                                '已选 ${_selected.length} 个对象 · ¥ ${Money(_selectedTotal)}',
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
    final receivableParties = _receivableParties;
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
                  _externalTotal == 0
                      ? '登记对外垫付或借出后会在这里合计'
                      : '预计可收回 ¥ ${Money(_externalRecoverable)}'
                            '${_externalLoss > 0 ? ' · 预计损失 ¥ ${Money(_externalLoss)}' : ''}'
                            ' · 按预计可收回计入总资产',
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
        if (pending.isEmpty) _emptyState(theme, '点「添加待收」登记对外垫付或借出的款项。'),
        if (receivableParties.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '对外待收', receivableParties.length, unit: '个对象'),
          for (final position in receivableParties)
            _partyTile(theme, position, selectable: true),
        ],
        if (internal.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '账户间待补回', internal.length),
          for (final borrow in internal)
            _borrowTile(theme, borrow, accountNames),
          _note(theme, '内部往来只影响单个账户的现金流，合并看净资产时相互抵消；补回请在账户页用资金转移。'),
        ],
      ],
    );
  }

  Widget _payablesTab(BuildContext context, ThemeData theme) {
    final creditAccounts = _creditAccounts;
    final payableParties = _payableParties;
    final internal = _internal;
    final accountNames = _accountNames();
    final total = _creditTotal + _externalPayableTotal;
    final empty =
        creditAccounts.isEmpty && payableParties.isEmpty && internal.isEmpty;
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
                  total == 0
                      ? '登记借入或欠款后会在这里合计'
                      : _trackingAccounts
                      ? '账户欠款与对外借入，计入总负债'
                      : '对外借入，计入待还',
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
        if (empty) _emptyState(theme, '点「添加待还」登记借入或欠款。'),
        if (creditAccounts.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '账户欠款', creditAccounts.length),
          for (final account in creditAccounts) _creditTile(theme, account),
        ],
        if (payableParties.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '对外待还', payableParties.length, unit: '个对象'),
          for (final position in payableParties)
            _partyTile(theme, position, selectable: false),
        ],
        if (internal.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '账户间待归还', internal.length),
          for (final borrow in internal)
            _payableTile(theme, borrow, accountNames),
          _note(theme, '同一笔内部往来会同时出现在待收和待还。'),
        ],
      ],
    );
  }

  /// 无债：两清或只登记过、当前没有未结往来的对象。
  Widget _settledTab(BuildContext context, ThemeData theme) {
    final settled = _settledParties;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        LedgerGlassCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('无债对象', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(
                  settled.isEmpty ? '暂时没有' : '${settled.length} 个',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '往来两清或没有未结欠条的对象；再记一笔往来后会回到待收或待还。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (settled.isEmpty) _emptyState(theme, '往来结清后会归到这里。'),
        if (settled.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionHeader(theme, '无债', settled.length, unit: '个对象'),
          for (final position in settled)
            _partyTile(theme, position, selectable: false),
        ],
      ],
    );
  }

  /// 一个往来对象一条：金额是待收待还合并后的净头寸。
  Widget _partyTile(
    ThemeData theme,
    PartyPosition position, {
    required bool selectable,
  }) {
    final net = position.netCents;
    final loss = position.receivableCents - position.recoverableCents;
    final details = [
      if (position.hasOpenBorrows)
        '${position.openBorrows.length} 笔未结'
      else
        '当前无未结往来',
      if (position.receivableCents > 0 && position.payableCents > 0)
        '待收 ¥ ${Money(position.receivableCents)} · '
            '待还 ¥ ${Money(position.payableCents)}',
      if (loss > 0) '预计损失 ¥ ${Money(loss)}',
      if (position.openBorrows.any((borrow) => borrow.originMissing))
        '有来源流水已删除',
      if (position.note.trim().isNotEmpty) position.note.trim(),
    ];
    final selected = _selected.contains(position.name);
    return Card(
      key: ValueKey('party-position-${position.name}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: LedgerListTile(
        contentPadding: const EdgeInsets.fromLTRB(4, 2, 14, 2),
        leading: selectable
            ? Checkbox(
                key: ValueKey('party-select-${position.name}'),
                value: selected,
                onChanged: _busy ? null : (value) => _toggle(position, value),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(
                  net >= 0 ? Icons.badge_outlined : Icons.receipt_long_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
        title: Text(position.name),
        subtitle: Text(details.join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              net == 0 ? '¥ 0' : '¥ ${Money(net.abs())}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (position.receivableBorrows.isNotEmpty)
              IconButton(
                key: ValueKey('party-settle-all-${position.name}'),
                tooltip: '记收回',
                onPressed: _busy
                    ? null
                    : () => _settlePartyReceivables(position),
                icon: const Icon(Icons.payments_outlined, size: 20),
              ),
          ],
        ),
        // 名下只有一笔欠条时，长按直接给出这笔的操作；多笔的进详情页逐笔处理。
        onLongPress: position.openBorrows.length == 1
            ? (_busy
                  ? null
                  : () => _showBorrowActions(position.openBorrows.first))
            : null,
        onTap: _busy ? null : () => _openParty(position.name),
      ),
    );
  }

  /// 对象行上的快捷记收回：逐笔按未收金额结清该对象的待收欠条。
  Future<void> _settlePartyReceivables(PartyPosition position) async {
    final targets = position.receivableBorrows;
    if (targets.isEmpty || _busy) return;
    final total = targets.fold(
      0,
      (sum, borrow) => sum + borrow.outstandingCents,
    );
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text('记「${position.name}」的收回？'),
        confirmLabel: '记收回',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: Text(
          '${targets.length} 笔共 ¥ ${Money(total)}，按每笔未收金额记收回；收回不计收入。',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _advances.settleAll(targets.map((borrow) => borrow.id)),
      '已记「${position.name}」的收回',
    );
  }

  Future<void> _openParty(String name) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PartyDetailPage(
          session: widget.session,
          partyName: name,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _selected.remove(name));
  }

  Widget _creditTile(ThemeData theme, Account account) {
    final owed = -(widget.session.view.balancesCents[account.id] ?? 0);
    final details = [
      accountTypeLabel(account.type),
      if (!account.claimed) '未注册',
      '欠款计入总负债',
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
      if (borrow.originMissing) '来源流水已删除',
      if (_trackingAccounts) accountNote,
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
            if (!external)
              IconButton(
                key: ValueKey('internal-repay-${borrow.id}'),
                tooltip: '记补回',
                onPressed: _busy ? null : () => _repayInternal(borrow),
                icon: const Icon(Icons.event_repeat, size: 20),
              ),
          ],
        ),
        onLongPress: _busy ? null : () => _showBorrowActions(borrow),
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

  /// 账户间待补回：内部往来不聚合到对象，仍按笔展示。
  Widget _borrowTile(
    ThemeData theme,
    Borrow borrow,
    Map<String, String> accountNames,
  ) {
    final origin = _originOf(borrow);
    final fromId = borrow.fromAccountId;
    final from = fromId == null ? null : (accountNames[fromId] ?? fromId);
    final toId = borrow.toAccountId;
    final to = toId == null ? null : (accountNames[toId] ?? toId);
    final title = '内部补回 · ${from ?? '账户'} → ${to ?? '其他账户'}';
    final details = [
      advanceStateLabel(borrow.advanceKind, borrow.state),
      if (borrow.dueAt != null) '约定 ${_dateText(borrow.dueAt!)}',
      if (borrow.reason.trim().isNotEmpty) borrow.reason,
      if (origin != null) '来源 ${origin.displayTitle}',
      if (borrow.originMissing) '来源流水已删除',
    ];
    final openable = origin != null && widget.onOpenBorrow != null;

    return Card(
      key: ValueKey('receivable-${borrow.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: LedgerListTile(
        contentPadding: const EdgeInsets.fromLTRB(4, 2, 14, 2),
        leading: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Icon(
            Icons.swap_horiz,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        title: Text(title),
        subtitle: Text(details.join(' · ')),
        trailing: Text(
          '¥ ${Money(borrow.outstandingCents)}',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        onLongPress: _busy ? null : () => _showBorrowActions(borrow),
        onTap: _busy || !openable
            ? null
            : () async {
                await widget.onOpenBorrow!(borrow);
                if (!mounted) return;
                setState(() {});
              },
      ),
    );
  }

  /// 账户间欠条记补回：候选是欠条待收回那一侧、还没挂别的往来的
  /// 入账转移腿。候选只建议，不自动应用；关联后欠条按关联金额减少。
  Future<void> _repayInternal(Borrow borrow) async {
    final recentLimit = widget.session.now.subtract(const Duration(days: 90));
    final candidates =
        widget.session.view
            .txnsOf()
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
                              (txn.accountId?.replaceFirst('acct:', '') ??
                                  '未记录账户'),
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('记补回失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Txn? _originOf(Borrow borrow) => widget.session.view
      .txnsOf()
      .where(
        (txn) =>
            txn.advanceId == borrow.id && txn.advanceRole == AdvanceRole.origin,
      )
      .firstOrNull;

  Map<String, String> _accountNames() => {
    for (final account in widget.session.view.accounts)
      account.id: account.displayName,
  };

  Widget _sectionHeader(
    ThemeData theme,
    String title,
    int count, {
    String unit = '笔',
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Row(
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(width: 8),
          Text(
            '$count $unit',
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
