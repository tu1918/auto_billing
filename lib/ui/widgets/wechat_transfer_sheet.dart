import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/wechat_transfer.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import './ledger_list_tile.dart';
import 'ledger_dropdown.dart';

String _two(int value) => value.toString().padLeft(2, '0');

String _dateTimeText(DateTime at) =>
    '${at.year}-${_two(at.month)}-${_two(at.day)} '
    '${_two(at.hour)}:${_two(at.minute)}:${_two(at.second)}';

String _amountText(int? cents) => cents == null ? '金额未识别' : '¥${Money(cents)}';

String _stateLabel(WechatTransferEventKind kind) => switch (kind) {
  WechatTransferEventKind.intent => '待转账',
  WechatTransferEventKind.initiated => '待对方确认',
  WechatTransferEventKind.confirmed => '对方已收款',
  WechatTransferEventKind.refunded => '已退还',
  WechatTransferEventKind.expired => '已过期退回',
};

int _waitingCount(
  WechatTransferState inbox, {
  required bool accountTrackingEnabled,
}) => inbox.transfers
    .where(
      (transfer) =>
          transfer.state == WechatTransferEventKind.initiated ||
          (accountTrackingEnabled && transfer.accountMissing) ||
          transfer.amountMissing,
    )
    .length;

/// 流水页资产卡下方的独立区块。三个桶都为空时不占位置。
final class WechatTransferCard extends StatelessWidget {
  const WechatTransferCard({
    super.key,
    required this.inbox,
    this.onTap,
    this.accountTrackingEnabled = true,
  });

  final WechatTransferState inbox;
  final VoidCallback? onTap;
  final bool accountTrackingEnabled;

  @override
  Widget build(BuildContext context) {
    final waiting = _waitingCount(
      inbox,
      accountTrackingEnabled: accountTrackingEnabled,
    );
    if (waiting == 0 && inbox.received.isEmpty && inbox.refunded.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: context.ledgerShapes.tileRadius,
        child: InkWell(
          onTap: onTap,
          borderRadius: context.ledgerShapes.tileRadius,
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
                          Text(
                            '待确认 $waiting',
                            style: theme.textTheme.bodySmall,
                          ),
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
/// 缺出账账户的待确认行直接在行下列出常用账户，点一下就能补上。
Future<void> showWechatTransferInboxSheet(
  BuildContext context, {
  required WechatTransferState inbox,
  required Map<String, Txn> txnsById,
  required List<Account> accounts,
  required Future<void> Function(WechatTransferView transfer) onAssignAccount,
  required Future<void> Function(
    WechatTransferView transfer,
    String accountHint,
  )
  onAssignAccountHint,
  required Future<void> Function(WechatTransferNotice notice) onMatch,
  required Future<void> Function(WechatTransferNotice notice) onAdd,
  required Future<void> Function(String sourceRawId) onIgnore,
  required void Function(Txn txn) onTxnTap,
  bool accountTrackingEnabled = true,
}) {
  return showLedgerModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _WechatTransferInboxSheet(
      inbox: inbox,
      txnsById: txnsById,
      accounts: accounts,
      onAssignAccount: onAssignAccount,
      onAssignAccountHint: onAssignAccountHint,
      onMatch: onMatch,
      onAdd: onAdd,
      onIgnore: onIgnore,
      onTxnTap: onTxnTap,
      accountTrackingEnabled: accountTrackingEnabled,
    ),
  );
}

class _WechatTransferInboxSheet extends StatefulWidget {
  const _WechatTransferInboxSheet({
    required this.inbox,
    required this.txnsById,
    required this.accounts,
    required this.onAssignAccount,
    required this.onAssignAccountHint,
    required this.onMatch,
    required this.onAdd,
    required this.onIgnore,
    required this.onTxnTap,
    required this.accountTrackingEnabled,
  });

  final WechatTransferState inbox;
  final Map<String, Txn> txnsById;
  final List<Account> accounts;
  final Future<void> Function(WechatTransferView transfer) onAssignAccount;
  final Future<void> Function(WechatTransferView transfer, String accountHint)
  onAssignAccountHint;
  final Future<void> Function(WechatTransferNotice notice) onMatch;
  final Future<void> Function(WechatTransferNotice notice) onAdd;
  final Future<void> Function(String sourceRawId) onIgnore;
  final void Function(Txn txn) onTxnTap;
  final bool accountTrackingEnabled;

  @override
  State<_WechatTransferInboxSheet> createState() =>
      _WechatTransferInboxSheetState();
}

class _WechatTransferInboxSheetState extends State<_WechatTransferInboxSheet> {
  /// 刚在面板里指定过账户的转账：不等父页面刷新，先把这行移出待确认。
  final _resolved = <String>{};
  final _handledNotices = <String>{};
  final _selectedNotices = <String>{};
  bool _assigning = false;
  bool _selecting = false;

  Future<void> _assign(WechatTransferView transfer, String hint) async {
    if (_assigning) return;
    setState(() => _assigning = true);
    try {
      await widget.onAssignAccountHint(transfer, hint);
      if (!mounted) return;
      setState(() => _resolved.add(transfer.transferId));
    } finally {
      if (mounted) setState(() => _assigning = false);
    }
  }

  /// 常用账户：零钱、零钱通在前，再补已注册的账户，最多五个。
  List<String> _quickAccounts() {
    final names = <String>['零钱', '零钱通'];
    for (final account in widget.accounts) {
      final name = account.displayName.trim();
      if (name.isEmpty || names.contains(name)) continue;
      names.add(name);
      if (names.length >= 5) break;
    }
    return names;
  }

  List<WechatTransferNotice> _visibleNotices(
    List<WechatTransferNotice> notices,
  ) => [
    for (final notice in notices)
      if (!_handledNotices.contains(notice.sourceRawId)) notice,
  ];

  void _toggleSelectionMode() {
    final notices = [
      ..._visibleNotices(widget.inbox.received),
      ..._visibleNotices(widget.inbox.refunded),
    ];
    setState(() {
      if (!_selecting) {
        _selecting = true;
        return;
      }
      final all = notices.map((notice) => notice.sourceRawId).toSet();
      if (all.isNotEmpty && _selectedNotices.containsAll(all)) {
        _selectedNotices.clear();
      } else {
        _selectedNotices
          ..clear()
          ..addAll(all);
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedNotices.clear();
    });
  }

  Future<void> _ignoreSelected() async {
    final notices = [
      ..._visibleNotices(widget.inbox.received),
      ..._visibleNotices(widget.inbox.refunded),
    ].where((notice) => _selectedNotices.contains(notice.sourceRawId)).toList();
    if (notices.isEmpty) return;
    for (final notice in notices) {
      await widget.onIgnore(notice.sourceRawId);
    }
    if (!mounted) return;
    setState(() {
      _handledNotices.addAll(notices.map((notice) => notice.sourceRawId));
      _selectedNotices.clear();
      _selecting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inbox = widget.inbox;
    final waiting = inbox.transfers
        .where(
          (transfer) =>
              !_resolved.contains(transfer.transferId) &&
              (transfer.state == WechatTransferEventKind.initiated ||
                  (widget.accountTrackingEnabled && transfer.accountMissing) ||
                  transfer.amountMissing),
        )
        .toList();
    final received = _visibleNotices(inbox.received);
    final refunded = _visibleNotices(inbox.refunded);
    final noticeCount = received.length + refunded.length;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('微信转账', style: theme.textTheme.titleLarge),
                      ),
                      if (noticeCount > 0)
                        IconButton(
                          key: const ValueKey('wechat-transfer-selection-mode'),
                          tooltip: _selecting ? '全选或取消全选' : '批量操作',
                          onPressed: _toggleSelectionMode,
                          icon: Icon(
                            _selecting
                                ? _selectedNotices.length == noticeCount
                                      ? Icons.deselect_outlined
                                      : Icons.checklist_outlined
                                : Icons.checklist_outlined,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (inbox.transfers.isEmpty &&
                      noticeCount == 0 &&
                      waiting.isEmpty)
                    const Text('没有需要处理的微信转账'),
                  if (waiting.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _SectionTitle('待确认', waiting.length),
                    for (final transfer in waiting) ...[
                      LedgerListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${transfer.counterparty} · ${_amountText(transfer.amountCents)}',
                        ),
                        subtitle: Text(
                          '${_dateTimeText(transfer.occurredAt)}'
                          ' · ${_stateLabel(transfer.state)}'
                          '${widget.accountTrackingEnabled ? ' · ${transfer.accountMissing
                                    ? '未确认出账账户'
                                    : transfer.accountInferred
                                    ? '${transfer.accountHint}（页面推断）'
                                    : transfer.accountHint}' : ''}',
                        ),
                        onTap: () async {
                          if (widget.accountTrackingEnabled &&
                              transfer.accountMissing) {
                            return;
                          }
                          Navigator.of(context).pop();
                          final txn = widget.txnsById[transfer.originalTxnId];
                          if (txn != null) widget.onTxnTap(txn);
                        },
                        trailing: transfer.amountMissing
                            ? TextButton(
                                onPressed: () async {
                                  Navigator.of(context).pop();
                                  await widget.onIgnore(transfer.sourceRawId);
                                },
                                child: const Text('忽略'),
                              )
                            : const Icon(Icons.chevron_right),
                      ),
                      if (widget.accountTrackingEnabled &&
                          transfer.accountMissing)
                        Padding(
                          padding: const EdgeInsets.only(left: 2, bottom: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              for (final name in _quickAccounts())
                                ActionChip(
                                  label: Text(name),
                                  onPressed: _assigning
                                      ? null
                                      : () => _assign(transfer, name),
                                ),
                              ActionChip(
                                avatar: const Icon(
                                  Icons.edit_outlined,
                                  size: 16,
                                ),
                                label: const Text('其他'),
                                onPressed: _assigning
                                    ? null
                                    : () async {
                                        Navigator.of(context).pop();
                                        await widget.onAssignAccount(transfer);
                                      },
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                  if (received.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _SectionTitle('对方已收款待匹配', received.length),
                    for (final notice in received)
                      _NoticeTile(
                        notice: notice,
                        label: '对方已收款',
                        allowAdd: true,
                        selectable: _selecting,
                        selected: _selectedNotices.contains(notice.sourceRawId),
                        onSelect: (selected) {
                          setState(() {
                            if (selected) {
                              _selectedNotices.add(notice.sourceRawId);
                            } else {
                              _selectedNotices.remove(notice.sourceRawId);
                            }
                          });
                        },
                        onMatch: widget.onMatch,
                        onAdd: widget.onAdd,
                        onIgnore: widget.onIgnore,
                      ),
                  ],
                  if (refunded.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _SectionTitle('已退还·过期待匹配', refunded.length),
                    for (final notice in refunded)
                      _NoticeTile(
                        notice: notice,
                        label: _stateLabel(notice.kind),
                        allowAdd: false,
                        selectable: _selecting,
                        selected: _selectedNotices.contains(notice.sourceRawId),
                        onSelect: (selected) {
                          setState(() {
                            if (selected) {
                              _selectedNotices.add(notice.sourceRawId);
                            } else {
                              _selectedNotices.remove(notice.sourceRawId);
                            }
                          });
                        },
                        onMatch: widget.onMatch,
                        onAdd: widget.onAdd,
                        onIgnore: widget.onIgnore,
                      ),
                  ],
                ],
              ),
            ),
            if (_selecting)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Material(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: context.ledgerShapes.tileRadius,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 10, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '已选 ${_selectedNotices.length} 条',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        TextButton(
                          onPressed: _exitSelection,
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 4),
                        FilledButton(
                          onPressed: _selectedNotices.isEmpty
                              ? null
                              : _ignoreSelected,
                          child: const Text('忽略所选'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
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
    required this.allowAdd,
    required this.selectable,
    required this.selected,
    required this.onSelect,
    required this.onMatch,
    required this.onAdd,
    required this.onIgnore,
  });

  final WechatTransferNotice notice;
  final String label;
  final bool allowAdd;
  final bool selectable;
  final bool selected;
  final ValueChanged<bool> onSelect;
  final Future<void> Function(WechatTransferNotice notice) onMatch;
  final Future<void> Function(WechatTransferNotice notice) onAdd;
  final Future<void> Function(String sourceRawId) onIgnore;

  @override
  Widget build(BuildContext context) {
    final noIdentity =
        notice.counterparty.trim().isEmpty && notice.amountCents == null;
    final actualAt = notice.receivedAt ?? notice.occurredAt;
    final timeText = notice.kind == WechatTransferEventKind.confirmed
        ? '已收款时间 ${_dateTimeText(actualAt)}'
        : _dateTimeText(actualAt);
    return LedgerListTile(
      contentPadding: EdgeInsets.zero,
      leading: selectable
          ? Checkbox(
              key: ValueKey('wechat-notice-select-${notice.sourceRawId}'),
              value: selected,
              onChanged: (value) => onSelect(value ?? false),
            )
          : null,
      title: Text(label),
      subtitle: Text(
        noIdentity
            ? '$timeText · 通知未带对方与金额'
            : '$timeText'
                  '${notice.amountCents == null ? '' : ' · ${_amountText(notice.amountCents)}'}'
                  '${notice.candidateTransferIds.isEmpty ? '' : ' · ${notice.candidateTransferIds.length} 个候选'}',
      ),
      onTap: () async {
        if (selectable) {
          onSelect(!selected);
          return;
        }
        Navigator.of(context).pop();
        await onMatch(notice);
      },
      trailing: selectable
          ? null
          : LedgerPopupMenu<_NoticeAction>(
              tooltip: '更多操作',
              icon: const Icon(Icons.more_vert, size: 18),
              onSelected: (action) async {
                Navigator.of(context).pop();
                switch (action) {
                  case _NoticeAction.match:
                    await onMatch(notice);
                  case _NoticeAction.add:
                    await onAdd(notice);
                  case _NoticeAction.ignore:
                    await onIgnore(notice.sourceRawId);
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: _NoticeAction.match,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(Icons.call_merge, size: 20),
                    title: Text('匹配转账'),
                  ),
                ),
                if (allowAdd)
                  const PopupMenuItem(
                    value: _NoticeAction.add,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.add, size: 20),
                      title: Text('添加流水'),
                    ),
                  ),
                const PopupMenuItem(
                  value: _NoticeAction.ignore,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(Icons.visibility_off_outlined, size: 20),
                    title: Text('忽略'),
                  ),
                ),
              ],
            ),
    );
  }
}

enum _NoticeAction { match, add, ignore }

/// 给某笔转账指定出账账户：已注册账户 + 常见钱包/银行卡文本输入。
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
  return showLedgerModalBottomSheet<String>(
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
                Text('选择出账账户', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  '${transfer.counterparty} · ${_amountText(transfer.amountCents)}'
                  ' · ${_dateTimeText(transfer.occurredAt)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                for (final option in options)
                  LedgerListTile(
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
  bool accountTrackingEnabled = true,
}) {
  final noIdentity =
      notice.counterparty.trim().isEmpty && notice.amountCents == null;
  final options = noIdentity
      ? const <WechatTransferView>[]
      : candidates.isNotEmpty
      ? candidates
      : available;
  return showLedgerModalBottomSheet<String>(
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
              if (candidates.isEmpty) const Text('这条终态事件没有自动候选，从待确认转账里手动选择：'),
              for (final candidate in options)
                LedgerListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(candidate.counterparty),
                  subtitle: Text(
                    '${_dateTimeText(candidate.occurredAt)}'
                    ' · ${_amountText(candidate.amountCents)}'
                    '${accountTrackingEnabled ? ' · ${candidate.accountMissing ? '未确认出账账户' : candidate.accountHint}' : ''}',
                  ),
                  onTap: () => Navigator.of(context).pop(candidate.transferId),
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
