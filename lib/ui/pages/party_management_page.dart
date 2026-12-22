import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../core/money.dart';
import '../../domain/derive_party_positions.dart';
import '../../domain/model/party.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../../domain/model/tray_page.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_more_menu.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/tab_swipe_physics.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'party_detail_page.dart';
import 'party_create_page.dart';
import 'smart_repayment_plans_page.dart';

/// 债务往来：管理往来对象（此前叫待收待还对象）。
///
/// 对象创建时不再分方向，展示时按名下欠条的净额决定它是债权对象
/// （对方欠我）、债务对象（我欠对方）还是无债对象。顶部按这个方向切换。
final class PartyManagementView extends StatefulWidget {
  const PartyManagementView({
    super.key,
    required this.session,
    this.contentTopInset = 0,
    this.bottomInset = 96,
    this.onChanged,
  });

  final LedgerSession session;
  final double contentTopInset;

  /// 列表末尾留白：托盘页取 96（底部托盘 + 呼吸位），独立页取安全区 + 32。
  final double bottomInset;
  final VoidCallback? onChanged;

  @override
  State<PartyManagementView> createState() => _PartyManagementViewState();
}

class _PartyManagementViewState extends State<PartyManagementView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  bool _busy = false;

  PartyUseCase get _parties => PartyUseCase(session: widget.session);

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
      _message(success);
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(String, String)?> _askName({
    required String title,
    String initialName = '',
    String initialNote = '',
  }) {
    final nameController = TextEditingController(text: initialName);
    final noteController = TextEditingController(text: initialNote);
    return showLedgerDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text(title),
        confirmLabel: '保存',
        onConfirm: () => Navigator.of(dialogContext).pop((
          nameController.text.trim(),
          noteController.text.trim(),
        )),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('party-name-field'),
              controller: nameController,
              autofocus: true,
              maxLength: 20,
              decoration: const InputDecoration(labelText: '对象名称'),
            ),
            TextField(
              key: const ValueKey('party-note-field'),
              controller: noteController,
              maxLength: 40,
              decoration: const InputDecoration(labelText: '备注（可选）'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addParty() async {
    final created = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => PartyCreatePage(session: widget.session),
      ),
    );
    if (!mounted || created == null) return;
    setState(() {});
    widget.onChanged?.call();
    _message('已新增对象「$created」');
  }

  Future<void> _rename(Party party) async {
    final input = await _askName(
      title: '重命名「${party.name}」',
      initialName: party.name,
      initialNote: party.note,
    );
    if (input == null ||
        input.$1.isEmpty ||
        (input.$1 == party.name && input.$2 == party.note) ||
        !mounted) {
      return;
    }
    await _run(
      () => _parties.rename(
        partyId: party.id,
        name: input.$1,
        note: input.$2,
      ),
      '已改名为「${input.$1}」',
    );
  }

  Future<void> _setArchived(Party party, bool archived) async {
    await _run(
      () => _parties.setArchived(partyId: party.id, archived: archived),
      archived ? '已停用「${party.name}」' : '已恢复「${party.name}」',
    );
  }

  Future<void> _register(String name) async {
    await _run(() => _parties.add(name), '已登记对象「$name」');
  }

  Future<void> _openDetail(String name) async {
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
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _openPlan(SmartRepaymentPlanProfile profile) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SmartRepaymentPlansPage(
          session: widget.session,
          initialProfileId: profile.id,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  List<PartyPosition> _positionsBy(PartyDirection direction) => [
    for (final position in derivePartyPositions(widget.session.view))
      if (position.direction == direction) position,
  ];

  String _hintText(PartyDirection direction) => switch (direction) {
    PartyDirection.receivable => '债权对象：对方欠我，净额为正。',
    PartyDirection.payable => '债务对象：我欠对方，净额为负。',
    PartyDirection.settled => '无债对象：名下往来已经两清。',
  };

  String _emptyText(PartyDirection direction) => switch (direction) {
    PartyDirection.receivable => '还没有债权对象。',
    PartyDirection.payable => '还没有债务对象。',
    PartyDirection.settled => '没有两清或无往来的对象。',
  };

  Widget _planTile(SmartRepaymentPlanProfile profile) {
    final theme = Theme.of(context);
    final occurrences = widget.session.smartRepaymentPlans
        .occurrencesOf(profile.id)
        .toList();
    final remaining = occurrences.fold<int>(
      0,
      (sum, item) => sum + (item.isSettled ? 0 : item.remainingCents),
    );
    final openCount = occurrences.where((item) => !item.isSettled).length;
    final details = [
      _planScheduleText(profile),
      if (openCount > 0) '$openCount 期待还' else '暂无待还',
    ];
    return LedgerListTile(
      key: ValueKey('debt-plan-${profile.id}'),
      title: Text(profile.title),
      subtitle: Text(details.join(' · ')),
      leading: Icon(
        Icons.credit_card_rounded,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '¥ ${Money(remaining)}',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ],
      ),
      onTap: () => _openPlan(profile),
    );
  }

  Widget _partyTile(PartyPosition position) {
    final theme = Theme.of(context);
    final net = position.netCents;
    final party = widget.session.view.parties.byName(position.name);
    final archived = party?.archived ?? false;
    final details = [
      if (position.hasOpenBorrows)
        '${position.openBorrows.length} 笔未结'
      else
        '当前无未结往来',
      if (position.note.trim().isNotEmpty) position.note.trim(),
      if (archived) '已停用',
    ];
    return LedgerListTile(
      key: ValueKey('party-manage-${position.name}'),
      title: Text(position.name),
      subtitle: Text(details.join(' · ')),
      leading: Icon(
        net > 0
            ? Icons.call_received_rounded
            : net < 0
            ? Icons.call_made_rounded
            : Icons.horizontal_rule_rounded,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '¥ ${Money(net.abs())}',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          LedgerPopupMenu<String>(
            key: ValueKey('party-menu-${position.name}'),
            onSelected: (value) {
              switch (value) {
                case 'rename':
                  if (party != null) _rename(party);
                case 'archive':
                  if (party != null) _setArchived(party, !archived);
                case 'register':
                  _register(position.name);
              }
            },
            itemBuilder: (context) => [
              if (party == null)
                const PopupMenuItem(value: 'register', child: Text('登记为对象'))
              else ...[
                const PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(
                  value: 'archive',
                  child: Text(archived ? '恢复' : '停用'),
                ),
              ],
            ],
          ),
        ],
      ),
      onTap: () => _openDetail(position.name),
    );
  }

  Widget _tabBody(PartyDirection direction) {
    final theme = Theme.of(context);
    final positions = _positionsBy(direction);
    final plans = direction == PartyDirection.payable
        ? widget.session.smartRepaymentPlans.profiles
              .where((profile) => !profile.archived)
              .toList()
        : const <SmartRepaymentPlanProfile>[];
    final archivedParties = direction == PartyDirection.settled
        ? [
            for (final party in widget.session.view.parties.parties)
              if (party.archived) party,
          ]
        : const <Party>[];
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.ledgerSpacing.pagePadding,
        12,
        context.ledgerSpacing.pagePadding,
        widget.bottomInset,
      ),
      children: [
        if (_busy) const LinearProgressIndicator(),
        Row(
          children: [
            Expanded(
              child: Text(
                _hintText(direction),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('party-add'),
              onPressed: _busy ? null : _addParty,
              icon: const Icon(Icons.add),
              label: const Text('新增对象'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (positions.isEmpty && plans.isEmpty)
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _emptyText(direction),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          LedgerGlassCard(
            child: Column(
              children: [
                for (final (index, profile) in plans.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 14,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  _planTile(profile),
                ],
                for (final (index, position) in positions.indexed) ...[
                  if (index > 0 || plans.isNotEmpty)
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 14,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  _partyTile(position),
                ],
              ],
            ),
          ),
        if (archivedParties.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('已停用', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          LedgerGlassCard(
            child: Column(
              children: [
                for (final party in archivedParties)
                  LedgerListTile(
                    key: ValueKey('party-archived-${party.name}'),
                    title: Text(party.name),
                    subtitle: const Text('停用后不进入选择器，历史往来照常显示'),
                    trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () => _setArchived(party, false),
                      child: const Text('恢复'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(padding: EdgeInsets.only(top: widget.contentTopInset)),
        TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '债权对象'),
            Tab(text: '债务对象'),
            Tab(text: '无债'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            physics: ledgerTabSwipePhysics,
            children: [
              _tabBody(PartyDirection.receivable),
              _tabBody(PartyDirection.payable),
              _tabBody(PartyDirection.settled),
            ],
          ),
        ),
      ],
    );
  }
}

/// 独立打开的「债务往来」页面；托盘里直接嵌 [PartyManagementView]。
final class PartyManagementPage extends StatelessWidget {
  const PartyManagementPage({
    super.key,
    required this.session,
    this.onChanged,
    this.prefs,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;
  final UiPrefsUseCase? prefs;

  @override
  Widget build(BuildContext context) {
    return LedgerPageShell(
      title: '债务往来',
      toolbar: PageToolbar(
        id: 'page-toolbar-debts',
        pinned: const [],
        menuActions: pageMoreMenuItems(
          page: TrayPage.debts,
          prefs: prefs,
          onChanged: onChanged,
          actions: [
            PageMoreAction(
              key: const ValueKey('debts-smart-repayment'),
              label: '智能还款计划',
              onSelected: () => unawaited(
                Navigator.of(context)
                    .push<bool>(
                      MaterialPageRoute<bool>(
                        builder: (_) => SmartRepaymentPlansPage(
                          session: session,
                          onChanged: onChanged,
                        ),
                      ),
                    )
                    .then((_) => onChanged?.call()),
              ),
            ),
          ],
        ),
      ),
      body: (context, contentTopInset) => PartyManagementView(
        session: session,
        contentTopInset: contentTopInset,
        bottomInset: LedgerPageShell.bottomInsetOf(context),
        onChanged: onChanged,
      ),
    );
  }
}

String _planScheduleText(SmartRepaymentPlanProfile profile) {
  final statement = profile.statementDay == null
      ? '出账日未设置'
      : '每月 ${profile.statementDay} 日出账';
  final due = profile.dueDay == null ? '还款日未设置' : '每月 ${profile.dueDay} 日还款';
  return '$statement · $due';
}
