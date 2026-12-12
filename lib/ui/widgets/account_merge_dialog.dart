import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import 'account_visuals.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';

/// 批量合并账户的选择结果。
final class AccountMergeSelection {
  const AccountMergeSelection({required this.fromIds, required this.intoId});

  final Set<String> fromIds;
  final String intoId;

  @override
  bool operator ==(Object other) =>
      other is AccountMergeSelection &&
      other.fromIds.length == fromIds.length &&
      other.fromIds.every(fromIds.contains) &&
      other.intoId == intoId;

  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(fromIds), intoId);
}

/// 三栏式账户合并：左侧待合并账户，中间方向，右侧保留账户。
Future<AccountMergeSelection?> showAccountMergeDialog(
  BuildContext context, {
  required List<Account> accounts,
  Set<String> initialFromIds = const {},
  String? initialIntoId,
}) {
  final live = accounts.where((account) => !account.deleted).toList();
  return showLedgerDialog<AccountMergeSelection>(
    context: context,
    builder: (_) => _AccountMergeDialog(
      accounts: live,
      initialFromIds: initialFromIds,
      initialIntoId: initialIntoId,
    ),
  );
}

final class _AccountMergeDialog extends StatefulWidget {
  const _AccountMergeDialog({
    required this.accounts,
    required this.initialFromIds,
    required this.initialIntoId,
  });

  final List<Account> accounts;
  final Set<String> initialFromIds;
  final String? initialIntoId;

  @override
  State<_AccountMergeDialog> createState() => _AccountMergeDialogState();
}

class _AccountMergeDialogState extends State<_AccountMergeDialog> {
  Set<String> _fromIds = {};
  String _intoId = '';

  @override
  void initState() {
    super.initState();
    _fromIds = {...widget.initialFromIds};
    _intoId =
        widget.initialIntoId ??
        widget.accounts
            .where((account) => !_fromIds.contains(account.id))
            .firstOrNull
            ?.id ??
        widget.accounts
            .where((account) => _fromIds.contains(account.id))
            .firstOrNull
            ?.id ??
        widget.accounts.first.id;
    _fromIds.remove(_intoId);
    if (_fromIds.isEmpty) {
      final fallback = widget.accounts
          .where((account) => account.id != _intoId)
          .firstOrNull;
      if (fallback != null) _fromIds.add(fallback.id);
    }
  }

  List<Account> get _sources =>
      widget.accounts.where((account) => account.id != _intoId).toList();

  List<Account> get _targets => widget.accounts;

  void _chooseTarget(String id) {
    if (id == _intoId) return;
    setState(() {
      final previousTarget = _intoId;
      _intoId = id;
      _fromIds
        ..remove(id)
        ..add(previousTarget);
    });
  }

  void _toggleSource(String id) {
    setState(() {
      if (!_fromIds.add(id)) _fromIds.remove(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accountById = {
      for (final account in widget.accounts) account.id: account,
    };
    final target = accountById[_intoId];

    return LedgerFormDialog(
      title: const Text('合并账户'),
      confirmLabel: '合并',
      confirmKey: const ValueKey('account-merge-confirm'),
      onConfirm: _fromIds.isEmpty
          ? null
          : () => Navigator.of(context).pop(
              AccountMergeSelection(fromIds: {..._fromIds}, intoId: _intoId),
            ),
      contentWidth: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '将合并 ${_fromIds.length} 个账户 → 保留 1 个账户'
              '${target == null ? '' : '：${target.displayName}'}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final stacked = constraints.maxWidth < 480;
                final sourcesPane = _MergePane(
                  title: '待合并账户',
                  maxHeight: stacked ? 180 : 240,
                  children: [
                    for (final account in _sources)
                      CheckboxListTile(
                        key: ValueKey('account-merge-from-${account.id}'),
                        dense: true,
                        value: _fromIds.contains(account.id),
                        onChanged: (_) => _toggleSource(account.id),
                        title: Text(account.displayName),
                        subtitle: Text(
                          '${accountTypeLabel(account.type)} · '
                          '余额 ${Money(account.openingBalanceCents)}',
                        ),
                      ),
                    if (_sources.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('没有可合并账户'),
                      ),
                  ],
                );
                final keepPane = _MergePane(
                  title: '保留账户',
                  maxHeight: stacked ? 180 : 240,
                  children: [
                    for (final account in _targets)
                      ListTile(
                        key: ValueKey('account-merge-into-${account.id}'),
                        dense: true,
                        selected: account.id == _intoId,
                        onTap: () => _chooseTarget(account.id),
                        leading: Icon(
                          account.id == _intoId
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                        ),
                        title: Text(account.displayName),
                        subtitle: Text(
                          '${accountTypeLabel(account.type)} · '
                          '余额 ${Money(account.openingBalanceCents)}',
                        ),
                      ),
                  ],
                );
                if (stacked) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      sourcesPane,
                      // 方向箭头只补充视觉含义，读屏语义由 ListTile 提供。
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Center(
                          child: ExcludeSemantics(
                            child: Icon(Icons.arrow_downward_rounded),
                          ),
                        ),
                      ),
                      keepPane,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: sourcesPane),
                    // 方向箭头只补充视觉含义，读屏语义由 ListTile 提供。
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: ExcludeSemantics(
                        child: Icon(Icons.arrow_forward_rounded),
                      ),
                    ),
                    Expanded(child: keepPane),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              '合并后原账户的流水会归到保留账户；余额不会自动相加，'
              '目标账户有校准记录时以目标账户为准。合并不可撤销，建议合并后校准一次。',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ],
        ),
      ),
    );
  }
}

final class _MergePane extends StatelessWidget {
  const _MergePane({
    required this.title,
    required this.children,
    this.maxHeight = 240,
  });

  final String title;
  final List<Widget> children;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: context.ledgerShapes.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Text(title, style: theme.textTheme.titleSmall),
            ),
            Flexible(
              child: SingleChildScrollView(child: Column(children: children)),
            ),
          ],
        ),
      ),
    );
  }
}
