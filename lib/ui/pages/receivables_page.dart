import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/advances.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../advance_labels.dart';
import '../widgets/ledger_glass_card.dart';

/// 待收：对外垫付 / 借出，以及账户之间的待补回。
/// 对外往来可以多选批量收回或结束；内部往来只展示，补回走资金转移。
final class ReceivablesPage extends StatefulWidget {
  const ReceivablesPage({
    super.key,
    required this.session,
    this.onOpenBorrow,
    this.onChanged,
  });

  final LedgerSession session;
  final Future<void> Function(Borrow borrow)? onOpenBorrow;
  final VoidCallback? onChanged;

  @override
  State<ReceivablesPage> createState() => _ReceivablesPageState();
}

class _ReceivablesPageState extends State<ReceivablesPage> {
  final Set<String> _selected = {};
  bool _busy = false;

  AdvanceUseCase get _advances => AdvanceUseCase(session: widget.session);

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
      _pending.where((borrow) => borrow.toAccountId == null).toList();

  List<Borrow> get _internal =>
      _pending.where((borrow) => borrow.toAccountId != null).toList();

  int get _externalTotal =>
      _external.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  int get _internalTotal =>
      _internal.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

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
    final pending = _pending;
    final external = _external;
    final internal = _internal;
    final accountNames = {
      for (final account in widget.session.view.accounts)
        account.id: account.displayName,
    };
    final allSelected =
        external.isNotEmpty &&
        _selected.containsAll(external.map((borrow) => borrow.id));

    return Scaffold(
      key: const ValueKey('receivables-page'),
      appBar: AppBar(
        title: const Text('待收'),
        actions: [
          if (external.isNotEmpty)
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
      body: ListView(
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
          if (pending.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 48),
              child: Column(
                children: [
                  Icon(
                    Icons.task_alt,
                    size: 48,
                    color: theme.colorScheme.outline,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '没有待收款项',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          if (external.isNotEmpty) ...[
            const SizedBox(height: 20),
            _sectionHeader(theme, '对外待收', external.length),
            for (final borrow in external)
              _borrowTile(
                context,
                theme,
                borrow,
                accountNames,
                selectable: true,
              ),
          ],
          if (internal.isNotEmpty) ...[
            const SizedBox(height: 20),
            _sectionHeader(theme, '账户间待补回', internal.length),
            for (final borrow in internal)
              _borrowTile(
                context,
                theme,
                borrow,
                accountNames,
                selectable: false,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
              child: Text(
                '内部往来只影响单个账户的现金流，合并看净资产时相互抵消；补回请在账户页用资金转移。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: _selected.isEmpty
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: LedgerGlassCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 10, 10),
                    child: Column(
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

  Widget _borrowTile(
    BuildContext context,
    ThemeData theme,
    Borrow borrow,
    Map<String, String> accountNames, {
    required bool selectable,
  }) {
    final view = widget.session.view;
    final origin = view.txns
        .where(
          (txn) =>
              txn.advanceId == borrow.id &&
              txn.advanceRole == AdvanceRole.origin,
        )
        .firstOrNull;
    final counterparty = borrow.externalParty?.trim();
    final from = accountNames[borrow.fromAccountId] ?? borrow.fromAccountId;
    final toId = borrow.toAccountId;
    final to = toId == null ? null : (accountNames[toId] ?? toId);
    final title = borrow.toAccountId != null
        ? '内部补回 · $from → ${to ?? '其他账户'}'
        : borrow.isReimbursement
        ? '报销垫付 · ${counterparty?.isNotEmpty == true ? counterparty : '外部'}'
        : '借出 · ${counterparty?.isNotEmpty == true ? counterparty : '外部'}';
    final details = [
      advanceStateLabel(borrow.advanceKind, borrow.state),
      if (borrow.dueAt != null) '约定 ${_dateText(borrow.dueAt!)}',
      if (borrow.reason.trim().isNotEmpty) borrow.reason,
      if (origin != null) '来源 ${origin.displayTitle}',
    ];
    final selected = _selected.contains(borrow.id);

    return Card(
      key: ValueKey('receivable-${borrow.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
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
        trailing: Text(
          '¥ ${Money(borrow.outstandingCents)}',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        onTap: _busy || widget.onOpenBorrow == null
            ? null
            : () async {
                await widget.onOpenBorrow!(borrow);
                if (!mounted) return;
                setState(() => _selected.remove(borrow.id));
              },
      ),
    );
  }
}

String _dateText(DateTime at) => '${at.month}月${at.day}日';
