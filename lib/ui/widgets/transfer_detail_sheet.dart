import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import 'source_badge.dart';
import 'txn_day_section.dart';

/// 资金转移详情里的写操作。整笔转移只有一个删除入口，两侧一起处理。
typedef TransferDetailActions = ({
  Future<void> Function() delete,
  void Function()? onChanged,
});

/// 一笔资金转移的详情：列表只留一行，转出、途经与转入都在这里。
/// 双方属于同一笔记录，不提供单独修改某一侧的操作，避免只改一条的错觉。
Future<void> showTransferDetailSheet(
  BuildContext context, {
  required TransferGroup group,
  required List<Txn> members,
  required LedgerView view,
  TransferDetailActions? actions,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _TransferDetailSheet(
      group: group,
      members: members,
      view: view,
      actions: actions,
    ),
  );
}

class _TransferDetailSheet extends StatefulWidget {
  const _TransferDetailSheet({
    required this.group,
    required this.members,
    required this.view,
    this.actions,
  });

  final TransferGroup group;
  final List<Txn> members;
  final LedgerView view;
  final TransferDetailActions? actions;

  @override
  State<_TransferDetailSheet> createState() => _TransferDetailSheetState();
}

class _TransferDetailSheetState extends State<_TransferDetailSheet> {
  bool _busy = false;

  String? _accountName(String? accountId) {
    if (accountId == null) return null;
    return widget.view.accounts
            .where((account) => account.id == accountId)
            .firstOrNull
            ?.displayName ??
        accountId.replaceFirst('acct:', '');
  }

  Future<void> _delete() async {
    final actions = widget.actions;
    if (actions == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这笔资金转移？'),
        content: const Text('转出与转入两侧会一起删除，原账单与导入历史不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await actions.delete();
      if (!mounted) return;
      actions.onChanged?.call();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已删除这笔资金转移')));
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('删除失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ordered = orderTransferMembers(widget.group, widget.members);
    final out = ordered
        .where((txn) => txn.direction == Direction.outflow)
        .firstOrNull;
    final incoming = ordered
        .where((txn) => txn.direction == Direction.inflow)
        .firstOrNull;
    final fromId = widget.group.fromAccountId ?? out?.accountId;
    final toId = widget.group.toAccountId ?? incoming?.accountId;
    final from = _accountName(fromId);
    final to = _accountName(toId);
    final via = <String>[];
    for (final txn in ordered) {
      final name = _accountName(txn.accountId);
      if (name == null || name == from || name == to) continue;
      if (!via.contains(name)) via.add(name);
    }
    final amount = (out ?? ordered.first).amountCents;
    final sameDay = ordered.every(
      (txn) =>
          txn.occurredAt.year == ordered.first.occurredAt.year &&
          txn.occurredAt.month == ordered.first.occurredAt.month &&
          txn.occurredAt.day == ordered.first.occurredAt.day,
    );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('资金转移', style: theme.textTheme.labelLarge),
                  const Spacer(),
                  if (_busy)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '¥ ${Money(amount)}',
                style: ledgerMoneyStyle(context, size: 34),
              ),
              const SizedBox(height: 4),
              Text(
                sameDay ? _dateText(ordered.first.occurredAt) : '跨天资金转移',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    if (from != null) _RouteLine(label: '转出', value: from),
                    if (via.isNotEmpty)
                      _RouteLine(label: '途经', value: via.join('、')),
                    if (to != null) _RouteLine(label: '转入', value: to),
                  ],
                ),
              ),
              const Divider(height: 32),
              Text('双方记录', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text('两侧属于同一笔资金转移，删除时会一起移除。', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              for (final txn in ordered)
                _LegRow(
                  txn: txn,
                  accountName: _accountName(txn.accountId) ?? txn.accountId,
                  role: _roleOf(txn, fromId: fromId, toId: toId),
                  sameDay: sameDay,
                ),
              if (widget.actions != null) ...[
                const Divider(height: 40),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('transfer-delete'),
                    onPressed: _busy ? null : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('删除这笔资金转移'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _roleOf(Txn txn, {String? fromId, String? toId}) {
  if (txn.accountId == fromId && txn.direction == Direction.outflow) {
    return '转出';
  }
  if (txn.accountId == toId && txn.direction == Direction.inflow) {
    return '转入';
  }
  return '途经';
}

class _RouteLine extends StatelessWidget {
  const _RouteLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 40,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegRow extends StatelessWidget {
  const _LegRow({
    required this.txn,
    required this.accountName,
    required this.role,
    required this.sameDay,
  });

  final Txn txn;
  final String accountName;
  final String role;
  final bool sameDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sources = sourcesLabel(txn.sources);
    final details = [
      role,
      _timeText(txn.occurredAt, sameDay: sameDay),
      if (sources.isNotEmpty) sources,
      if (txn.status == TxnStatus.pending) '待对方确认',
      if (txn.isRefunded) '已退款',
      if (txn.isClosed) '已关闭',
    ];
    final amountColor = txnAmountColor(txn, colors);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              txn.direction == Direction.inflow
                  ? Icons.south_west
                  : Icons.north_east,
              size: 17,
              color: amountColor ?? colors.onSurface,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  accountName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  details.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            txnAmountText(txn),
            style: ledgerMoneyStyle(
              context,
              size: 15,
              color: amountColor,
              weight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

String _dateText(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)}';
}

String _timeText(DateTime at, {required bool sameDay}) {
  String two(int value) => value.toString().padLeft(2, '0');
  final time = '${two(at.hour)}:${two(at.minute)}';
  return sameDay ? time : '${_dateText(at)} $time';
}
