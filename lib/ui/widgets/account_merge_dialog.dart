import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_visuals.dart';
import 'ledger_modal_sheet.dart';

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

/// 底部弹层里直接从本次已选账户中选择保留账户。
Future<AccountMergeSelection?> showAccountMergeDialog(
  BuildContext context, {
  required List<Account> accounts,
  Set<String> initialFromIds = const {},
  String? initialIntoId,
}) {
  final live = accounts.where((account) => !account.deleted).toList();
  if (live.length < 2) return Future<AccountMergeSelection?>.value();
  return showLedgerModalBottomSheet<AccountMergeSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _AccountMergeSheet(
      accounts: live,
      initialFromIds: initialFromIds,
      initialIntoId: initialIntoId,
    ),
  );
}

final class _AccountMergeSheet extends StatefulWidget {
  const _AccountMergeSheet({
    required this.accounts,
    required this.initialFromIds,
    required this.initialIntoId,
  });

  final List<Account> accounts;
  final Set<String> initialFromIds;
  final String? initialIntoId;

  @override
  State<_AccountMergeSheet> createState() => _AccountMergeSheetState();
}

class _AccountMergeSheetState extends State<_AccountMergeSheet> {
  late String _intoId;

  @override
  void initState() {
    super.initState();
    _intoId =
        widget.initialIntoId ??
        widget.accounts
            .where((account) => !widget.initialFromIds.contains(account.id))
            .firstOrNull
            ?.id ??
        widget.accounts
            .where((account) => widget.initialFromIds.contains(account.id))
            .firstOrNull
            ?.id ??
        widget.accounts.first.id;
  }

  /// 未选为保留账户的账户都会合并；来源不再单独编辑。
  Set<String> get _fromIds => widget.accounts
      .where((account) => account.id != _intoId)
      .map((account) => account.id)
      .toSet();

  void _chooseTarget(String id) {
    if (id == _intoId) return;
    setState(() => _intoId = id);
  }

  void _confirm() {
    Navigator.of(context)
        .pop(AccountMergeSelection(fromIds: _fromIds, intoId: _intoId));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return LedgerModalSheet(
      title: '合并账户',
      subtitle: '从已选账户里选择 1 个保留账户',
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          const Spacer(),
          FilledButton(
            key: const ValueKey('account-merge-confirm'),
            onPressed: _fromIds.isEmpty ? null : _confirm,
            child: const Text('合并'),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MergePane(
            title: '选择保留账户',
            children: [
              for (final account in widget.accounts)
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
          ),
          const SizedBox(height: 12),
          Text(
            '流水会并入保留账户；余额不变；不可撤销。',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
          ),
        ],
      ),
    );
  }
}

/// 保留账户单列表；超高内容由底部弹层骨架统一滚动。
final class _MergePane extends StatelessWidget {
  const _MergePane({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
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
          Column(children: children),
        ],
      ),
    );
  }
}
