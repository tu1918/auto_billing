import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/wechat_transfer.dart';

String _two(int value) => value.toString().padLeft(2, '0');

String _dateTimeText(DateTime at) =>
    '${at.year}-${_two(at.month)}-${_two(at.day)} '
    '${_two(at.hour)}:${_two(at.minute)}:${_two(at.second)}';

String _amountText(int? cents) =>
    cents == null ? '金额未识别' : '¥${Money(cents)}';

String _stateLabel(WechatTransferEventKind kind) => switch (kind) {
  WechatTransferEventKind.intent => '待转账',
  WechatTransferEventKind.initiated => '待对方确认',
  WechatTransferEventKind.confirmed => '对方已收款',
  WechatTransferEventKind.refunded => '已退还',
  WechatTransferEventKind.expired => '已过期退回',
};

int _waitingCount(WechatTransferState inbox) => inbox.transfers
    .where(
      (transfer) =>
          transfer.state == WechatTransferEventKind.initiated ||
          transfer.accountMissing ||
          transfer.amountMissing,
    )
    .length;

/// 流水页资产卡下方的独立区块。三个桶都为空时不占位置。
final class WechatTransferCard extends StatelessWidget {
  const WechatTransferCard({super.key, required this.inbox, this.onTap});

  final WechatTransferState inbox;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final waiting = _waitingCount(inbox);
    if (waiting == 0 && inbox.received.isEmpty && inbox.refunded.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.swap_horiz_rounded, color: colors.secondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('微信转账', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text('待确认 $waiting', style: theme.textTheme.bodySmall),
                          Text(
                            '对方已收款 ${inbox.received.length}',
                            style: theme.textTheme.bodySmall,
                          ),
                          Text(
                            '已退还·过期 ${inbox.refunded.length}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.chevron_right, color: colors.secondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 三个桶的分组列表。终态行按通知类型分流：无身份通知只提示打开详情页。
Future<void> showWechatTransferInboxSheet(
  BuildContext context, {
  required WechatTransferState inbox,
  required Map<String, Txn> txnsById,
  required List<Account> accounts,
  required Future<void> Function(WechatTransferView transfer) onAssignAccount,
  required Future<void> Function(WechatTransferNotice notice) onMatch,
  required Future<void> Function(String sourceRawId) onIgnore,
  required void Function(Txn txn) onTxnTap,
}) {
  final waiting = inbox.transfers
      .where(
        (transfer) =>
            transfer.state == WechatTransferEventKind.initiated ||
            transfer.accountMissing ||
            transfer.amountMissing,
      )
      .toList();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text('微信转账', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (inbox.transfers.isEmpty &&
                inbox.received.isEmpty &&
                inbox.refunded.isEmpty)
              const Text('没有需要处理的微信转账'),
            if (waiting.isNotEmpty) ...[
              const SizedBox(height: 8),
              _SectionTitle('待确认', waiting.length),
              for (final transfer in waiting)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${transfer.counterparty} · ${_amountText(transfer.amountCents)}',
                  ),
                  subtitle: Text(
                    '${_dateTimeText(transfer.occurredAt)}'
                    ' · ${_stateLabel(transfer.state)}'
                    ' · ${transfer.accountMissing ? '未确认出账账户' : transfer.accountInferred ? '${transfer.accountHint}（页面推断）' : transfer.accountHint}',
                  ),
                  onTap: () async {
                    Navigator.of(context).pop();
                    if (transfer.accountMissing) {
                      await onAssignAccount(transfer);
                      return;
                    }
                    final txn = txnsById[transfer.originalTxnId];
                    if (txn != null) onTxnTap(txn);
                  },
                  trailing: transfer.amountMissing
                      ? TextButton(
                          onPressed: () async {
                            Navigator.of(context).pop();
                            await onIgnore(transfer.sourceRawId);
                          },
                          child: const Text('忽略'),
                        )
                      : const Icon(Icons.chevron_right),
                ),
            ],
            if (inbox.received.isNotEmpty) ...[
              const SizedBox(height: 8),
              _SectionTitle('对方已收款待匹配', inbox.received.length),
              for (final notice in inbox.received)
                _NoticeTile(
                  notice: notice,
                  label: '对方已收款',
                  onMatch: onMatch,
                  onIgnore: onIgnore,
                ),
            ],
            if (inbox.refunded.isNotEmpty) ...[
              const SizedBox(height: 8),
              _SectionTitle('已退还·过期待匹配', inbox.refunded.length),
              for (final notice in inbox.refunded)
                _NoticeTile(
                  notice: notice,
                  label: _stateLabel(notice.kind),
                  onMatch: onMatch,
                  onIgnore: onIgnore,
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, this.count);

  final String text;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Text(
        '$text $count',
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _NoticeTile extends StatelessWidget {
  const _NoticeTile({
    required this.notice,
    required this.label,
    required this.onMatch,
    required this.onIgnore,
  });

  final WechatTransferNotice notice;
  final String label;
  final Future<void> Function(WechatTransferNotice notice) onMatch;
  final Future<void> Function(String sourceRawId) onIgnore;

  @override
  Widget build(BuildContext context) {
    final noIdentity = notice.counterparty.trim().isEmpty &&
        notice.amountCents == null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(
        noIdentity
            ? '${_dateTimeText(notice.recordedAt)} · 通知未带对方与金额'
            : '${_dateTimeText(notice.recordedAt)}'
                  '${notice.amountCents == null ? '' : ' · ${_amountText(notice.amountCents)}'}'
                  '${notice.candidateTransferIds.isEmpty ? '' : ' · ${notice.candidateTransferIds.length} 个候选'}',
      ),
      onTap: () async {
        Navigator.of(context).pop();
        await onMatch(notice);
      },
      trailing: TextButton(
        onPressed: () async {
          Navigator.of(context).pop();
          await onIgnore(notice.sourceRawId);
        },
        child: const Text('忽略'),
      ),
    );
  }
}

/// 给某笔转账指定出账账户：已认领账户 + 常见钱包/银行卡文本输入。
Future<String?> showWechatTransferAccountSheet(
  BuildContext context, {
  required WechatTransferView transfer,
  required List<Account> accounts,
}) {
  final controller = TextEditingController();
  final options = <String>[
    for (final account in accounts) account.displayName,
    if (!accounts.any((account) => account.displayName == '零钱')) '零钱',
    if (!accounts.any((account) => account.displayName == '零钱通')) '零钱通',
  ];
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final insets = MediaQuery.viewInsetsOf(context);
      return Padding(
        padding: EdgeInsets.only(bottom: insets.bottom),
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight:
                  (MediaQuery.sizeOf(context).height - insets.bottom) * 0.85,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(
                  '选择出账账户',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  '${transfer.counterparty} · ${_amountText(transfer.amountCents)}'
                  ' · ${_dateTimeText(transfer.occurredAt)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                for (final option in options)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(option),
                    onTap: () => Navigator.of(context).pop(option),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: '其他账户',
                    hintText: '例如 工商银行储蓄卡(5590)',
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () {
                      final value = controller.text.trim();
                      if (value.isEmpty) return;
                      Navigator.of(context).pop(value);
                    },
                    child: const Text('确定'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 把一条终态事件指到某笔待确认转账。无候选时不猜，只提示打开详情页。
Future<String?> showWechatTransferMatchSheet(
  BuildContext context, {
  required WechatTransferNotice notice,
  required List<WechatTransferView> candidates,
  List<WechatTransferView> available = const [],
}) {
  final noIdentity =
      notice.counterparty.trim().isEmpty && notice.amountCents == null;
  final options = noIdentity
      ? const <WechatTransferView>[]
      : candidates.isNotEmpty
      ? candidates
      : available;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text('匹配转账', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (options.isEmpty)
              Text(
                noIdentity
                    ? '去微信打开对应的转账详情页，按转账时间匹配；也可以先忽略这条通知。'
                    : '没有可选的待确认转账；去微信打开对应的转账详情页，或先忽略。',
              )
            else ...[
              if (candidates.isEmpty)
                const Text('这条终态事件没有自动候选，从待确认转账里手动选择：'),
              for (final candidate in options)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(candidate.counterparty),
                  subtitle: Text(
                    '${_dateTimeText(candidate.occurredAt)}'
                    ' · ${_amountText(candidate.amountCents)}'
                    ' · ${candidate.accountMissing ? '未确认出账账户' : candidate.accountHint}',
                  ),
                  onTap: () =>
                      Navigator.of(context).pop(candidate.transferId),
                ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
