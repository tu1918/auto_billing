import 'package:flutter/material.dart';

import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/payment_path.dart';
import 'source_badge.dart';
import 'txn_day_section.dart';

/// 一笔流水的全部可见信息，以及它在同一次支付里的其他记录。
Future<void> showTxnDetailSheet(
  BuildContext context, {
  required Txn txn,
  required LedgerView view,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _TxnDetailSheet(txn: txn, view: view),
  );
}

class _TxnDetailSheet extends StatelessWidget {
  const _TxnDetailSheet({required this.txn, required this.view});

  final Txn txn;
  final LedgerView view;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final txnsById = {for (final item in view.txns) item.id: item};
    final account = view.accounts
        .where((item) => item.id == txn.accountId)
        .firstOrNull;
    final accountName = account?.displayName ?? txn.accountId;
    final path = view.paths
        .where((item) => item.txnIds.contains(txn.id))
        .firstOrNull;
    final pathTxns =
        path?.txnIds
            .map((id) => txnsById[id])
            .whereType<Txn>()
            .toList() ??
        const <Txn>[];
    final platforms = txn.platforms.toList()
      ..sort((a, b) => a.index.compareTo(b.index));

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
                  Text('流水详情', style: theme.textTheme.labelLarge),
                  const Spacer(),
                  if (!txn.isEffective)
                    _StatusPill(
                      label: txn.isRefunded ? '已退款' : '已关闭',
                      color: colors.error,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (platforms.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final platform in platforms)
                      _PlatformPill(
                        label: txnPlatformLabel(platform),
                        color: txnPlatformColor(platform, colors),
                      ),
                  ],
                ),
              const SizedBox(height: 8),
              Text(_titleOf(txn), style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                txnAmountText(txn),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: txnAmountColor(txn, colors),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_flowLabel(txn.flow)} · ${_statusLabel(txn.status)}',
                style: theme.textTheme.bodySmall,
              ),
              const Divider(height: 32),
              _DetailRow(label: '时间', value: _dateTimeText(txn.occurredAt)),
              _DetailRow(label: '账户', value: accountName),
              _DetailRow(label: '收支', value: _flowLabel(txn.flow)),
              _DetailRow(label: '状态', value: _statusLabel(txn.status)),
              _DetailRow(
                label: '对方',
                value: txn.counterparty.trim().isEmpty
                    ? '未提供'
                    : txn.counterparty,
              ),
              _DetailRow(
                label: '说明',
                value: txn.description.trim().isEmpty
                    ? '未提供'
                    : txn.description,
              ),
              const Divider(height: 32),
              _DetailRow(
                label: '来源',
                value: fullSourcesLabel(txn.sources).isEmpty
                    ? '未提供'
                    : fullSourcesLabel(txn.sources),
              ),
              _DetailRow(
                label: '平台',
                value: platforms.isEmpty
                    ? '未提供'
                    : platforms.map(txnPlatformLabel).join('、'),
              ),
              _DetailRow(
                label: '单号',
                value: txn.externalId?.trim().isNotEmpty ?? false
                    ? txn.externalId!
                    : '未提供',
              ),
              _DetailRow(label: '层级', value: _layerLabel(txn.layer)),
              _DetailRow(label: '渠道', value: _channelLabel(txn.channel)),
              if (txn.rowIndex > 0)
                _DetailRow(label: '账单行号', value: '第 ${txn.rowIndex} 行'),
              if (path != null && pathTxns.length > 1) ...[
                const Divider(height: 32),
                Text('同一次支付', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  _pathStateLabel(path.state),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                for (final member in pathTxns)
                  _RelatedTxnRow(
                    txn: member,
                    account: view.accounts
                        .where((item) => item.id == member.accountId)
                        .firstOrNull,
                    isCurrent: member.id == txn.id,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _RelatedTxnRow extends StatelessWidget {
  const _RelatedTxnRow({
    required this.txn,
    required this.account,
    required this.isCurrent,
  });

  final Txn txn;
  final Account? account;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(_layerLabel(txn.layer), style: theme.textTheme.labelSmall),
          ),
          Expanded(
            child: Text(
              [
                _titleOf(txn),
                ?account?.displayName,
                if (isCurrent) '当前',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            txnAmountText(txn),
            style: theme.textTheme.bodySmall?.copyWith(
              color: txnAmountColor(txn, colors),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlatformPill extends StatelessWidget {
  const _PlatformPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

String _titleOf(Txn txn) {
  if (txn.counterparty.trim().isNotEmpty) return txn.counterparty.trim();
  if (txn.description.trim().isNotEmpty) return txn.description.trim();
  return '无对方信息';
}

String _flowLabel(FlowKind flow) => switch (flow) {
  FlowKind.income => '收入',
  FlowKind.expense => '支出',
  FlowKind.transfer => '转账',
  FlowKind.investmentIn => '理财赎回',
  FlowKind.investmentOut => '理财申购',
  FlowKind.yieldIncome => '收益',
  FlowKind.adjustment => '余额校准',
  FlowKind.excluded => '不计入',
};

String _statusLabel(TxnStatus status) => switch (status) {
  TxnStatus.ok => '正常',
  TxnStatus.refunded => '已退款',
  TxnStatus.closed => '已关闭',
};

String _layerLabel(PaymentLayer layer) => switch (layer) {
  PaymentLayer.order => '订单',
  PaymentLayer.payment => '支付',
  PaymentLayer.leg => '资金腿',
};

String _channelLabel(String? channel) {
  if (channel == null || channel.trim().isEmpty) return '未提供';
  return switch (channel) {
    'wechat' => '微信',
    'alipay' => '支付宝',
    'meituan' => '美团',
    'jd' => '京东',
    _ => channel,
  };
}

String _pathStateLabel(PathState state) => switch (state) {
  PathState.complete => '订单、支付、资金腿齐全',
  PathState.missingOrder => '缺平台订单',
  PathState.missingPayment => '缺支付记录',
  PathState.missingLeg => '缺资金扣款',
  PathState.ambiguous => '待确认',
};

String _dateTimeText(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}
