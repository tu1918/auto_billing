import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/payment_path.dart';
import '../theme/ledger_theme.dart';
import 'source_badge.dart';
import 'transfer_mark_dialog.dart';
import 'txn_day_section.dart';

/// 详情弹层里的写操作。调用方已经绑定好当前流水。
typedef TxnDetailActions = ({
  Future<void> Function(FlowKind flow) setFlow,
  Future<void> Function({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  })
  setTransfer,
  Future<void> Function(String accountId) setAccount,
  Future<void> Function(String counterparty) setCounterparty,
  Future<void> Function() delete,
  void Function()? onChanged,
});

/// 一笔流水的全部可见信息，以及它在同一次支付里的其他记录。
/// 传入 [actions] 时账户、收支、对方可改，底部出现删除入口。
Future<void> showTxnDetailSheet(
  BuildContext context, {
  required Txn txn,
  required LedgerView view,
  TxnDetailActions? actions,
  void Function(Txn txn)? onOpenTxn,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _TxnDetailSheet(
      txn: txn,
      view: view,
      actions: actions,
      onOpenTxn: onOpenTxn,
    ),
  );
}

class _TxnDetailSheet extends StatefulWidget {
  const _TxnDetailSheet({
    required this.txn,
    required this.view,
    this.actions,
    this.onOpenTxn,
  });

  final Txn txn;
  final LedgerView view;
  final TxnDetailActions? actions;
  final void Function(Txn txn)? onOpenTxn;

  @override
  State<_TxnDetailSheet> createState() => _TxnDetailSheetState();
}

class _TxnDetailSheetState extends State<_TxnDetailSheet> {
  late Txn _txn = widget.txn;
  bool _busy = false;

  /// 本次弹层里刚保存的资金转移设置。父视图刷新前，再次打开对话框时
  /// 先用它回填，避免看起来像没保存。
  TransferMarkInput? _lastTransfer;

  TxnDetailActions? get _actions => widget.actions;

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _setFlow(FlowKind flow) async {
    final actions = _actions;
    if (actions == null || _busy) return;
    setState(() => _busy = true);
    try {
      await actions.setFlow(flow);
      if (!mounted) return;
      setState(() {
        _txn = _txn.copyWith(
          flow: flow,
          direction: switch (flow) {
            FlowKind.income => Direction.inflow,
            FlowKind.expense => Direction.outflow,
            _ => _txn.direction,
          },
        );
      });
      actions.onChanged?.call();
      _message('已改为${_flowLabel(flow)}');
    } catch (error) {
      if (mounted) _message('修改状态失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markTransfer() async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final stored = _lastTransfer;
    final current = stored == null
        ? widget.view.borrows
              .where((borrow) => borrow.id == 'transferMark:${_txn.id}')
              .firstOrNull
        : stored.needsRepay
        ? Borrow(
            id: 'transferMark:${_txn.id}',
            fromAccountId: stored.fromAccountId ?? _txn.accountId,
            toAccountId: stored.toAccountId ?? _txn.accountId,
            amountCents: _txn.amountCents,
            borrowedAt: _txn.occurredAt,
            dueAt: null,
            reason: '资金转移',
            repaidCents: 0,
          )
        : null;
    final input = await showTransferMarkDialog(
      context,
      txn: _txn,
      accounts: widget.view.accounts,
      current: current,
    );
    if (input == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await actions.setTransfer(
        fromAccountId: input.fromAccountId,
        toAccountId: input.toAccountId,
        needsRepay: input.needsRepay,
      );
      if (!mounted) return;
      setState(() {
        _lastTransfer = input;
        _txn = _txn.copyWith(flow: FlowKind.transfer);
      });
      actions.onChanged?.call();
      _message(input.needsRepay ? '已改为资金转移，需要补回' : '已改为资金转移');
    } catch (error) {
      if (mounted) _message('修改状态失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setAccount(String accountId) async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final account = widget.view.accounts
        .where((item) => item.id == accountId)
        .firstOrNull;
    setState(() => _busy = true);
    try {
      await actions.setAccount(accountId);
      if (!mounted) return;
      setState(() => _txn = _txn.copyWith(accountId: accountId));
      actions.onChanged?.call();
      _message('已改为「${account?.displayName ?? accountId}」');
    } catch (error) {
      if (mounted) _message('修改账户失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setCounterparty(String counterparty) async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final text = counterparty.trim();
    setState(() => _busy = true);
    try {
      await actions.setCounterparty(text);
      if (!mounted) return;
      setState(() => _txn = _txn.copyWith(counterparty: text));
      actions.onChanged?.call();
      _message(text.isEmpty ? '已清空对方' : '已把对方改为「$text」');
    } catch (error) {
      if (mounted) _message('编辑对方失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFlow() async {
    if (_actions == null) return;
    final current = _manualFlowOf(_txn.flow);
    final picked = await showDialog<FlowKind>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('修改收支状态'),
        children: [
          for (final flow in const [
            FlowKind.expense,
            FlowKind.income,
            FlowKind.excluded,
            FlowKind.transfer,
          ])
            ListTile(
              title: Text(_flowLabel(flow)),
              trailing: current == flow ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop(flow),
            ),
        ],
      ),
    );
    if (picked == FlowKind.transfer) {
      await _markTransfer();
    } else if (picked != null && picked != _txn.flow) {
      await _setFlow(picked);
    }
  }

  Future<void> _editCounterparty() async {
    if (_actions == null) return;
    final accounts = widget.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final picked = await showDialog<String>(
      context: context,
      builder: (context) =>
          _CounterpartyDialog(initial: _txn.counterparty, accounts: accounts),
    );
    if (picked != null) await _setCounterparty(picked);
  }

  Future<void> _delete() async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这笔流水？'),
        content: Text(
          '${_titleOf(_txn)} · ¥ ${Money(_txn.amountCents)}\n'
          '删除后本机账本不再显示，导入的账单原件不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await actions.delete();
      if (!mounted) return;
      actions.onChanged?.call();
      _message('已删除');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('删除失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final txnsById = {for (final item in widget.view.txns) item.id: item};
    final account = widget.view.accounts
        .where((item) => item.id == _txn.accountId)
        .firstOrNull;
    final accountName = account?.displayName ?? _txn.accountId;
    final accountOptions = widget.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final path = widget.view.paths
        .where((item) => item.txnIds.contains(_txn.id))
        .firstOrNull;
    final pathTxns =
        path?.txnIds.map((id) => txnsById[id]).whereType<Txn>().toList() ??
        const <Txn>[];
    final platforms = _txn.platforms.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final refundLink = widget.view.wechatTransferInbox.refunds
        .where(
          (link) =>
              link.originalTxnId == _txn.id || link.refundTxnId == _txn.id,
        )
        .firstOrNull;
    final isOriginalLeg = refundLink?.originalTxnId == _txn.id;
    final linkedTxn = refundLink == null
        ? null
        : txnsById[isOriginalLeg
              ? refundLink.refundTxnId
              : refundLink.originalTxnId];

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
                  if (_actions != null) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '账户、收支与对方可点击修改',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (!_txn.isEffective)
                    _StatusPill(
                      label: _txn.isRefunded ? '已退款' : '已关闭',
                      color: colors.error,
                    ),
                ],
              ),
              if (_busy) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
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
              Text(_titleOf(_txn), style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                txnAmountText(_txn),
                style: ledgerMoneyStyle(
                  context,
                  size: 34,
                  color: txnAmountColor(_txn, colors),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_txnFlowLabel(_txn)} · ${_statusLabel(_txn.status)}',
                style: theme.textTheme.bodySmall,
              ),
              const Divider(height: 32),
              _DetailRow(label: '时间', value: _dateTimeText(_txn.occurredAt)),
              _EditableAccountRow(
                value: accountName,
                hint: _txn.isAccountUnread
                    ? '账户未识别，先按默认账户显示；点击下拉选择'
                    : '点击下拉选择账户',
                accounts: accountOptions,
                selectedId: _txn.accountId,
                onSelected: _actions == null ? null : _setAccount,
              ),
              _EditableDetailRow(
                label: '收支',
                value: _txnFlowLabel(_txn),
                hint: '点击修改收支口径',
                onTap: _actions == null ? null : _pickFlow,
                editKey: const ValueKey('txn-edit-flow'),
              ),
              _DetailRow(label: '状态', value: _statusLabel(_txn.status)),
              _EditableDetailRow(
                label: '对方',
                value: _txn.counterparty.trim().isEmpty
                    ? '未提供'
                    : _txn.counterparty,
                hint: '点击修改对方',
                onTap: _actions == null ? null : _editCounterparty,
                editKey: const ValueKey('txn-edit-counterparty'),
              ),
              _DetailRow(
                label: '说明',
                value: _txn.description.trim().isEmpty
                    ? '未提供'
                    : _txn.description,
              ),
              const Divider(height: 32),
              _DetailRow(
                label: '来源',
                value: fullSourcesLabel(_txn.sources).isEmpty
                    ? '未提供'
                    : fullSourcesLabel(_txn.sources),
              ),
              _DetailRow(
                label: '平台',
                value: platforms.isEmpty
                    ? '未提供'
                    : platforms.map(txnPlatformLabel).join('、'),
              ),
              _DetailRow(
                label: '单号',
                value: _txn.externalId?.trim().isNotEmpty ?? false
                    ? _txn.externalId!
                    : '未提供',
              ),
              _DetailRow(label: '层级', value: _layerLabel(_txn.layer)),
              _DetailRow(label: '渠道', value: _channelLabel(_txn.channel)),
              if (linkedTxn != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('关联流水'),
                  subtitle: Text(isOriginalLeg ? '退款到账' : '原支出'),
                  trailing: widget.onOpenTxn == null
                      ? null
                      : const Text('查看'),
                  onTap: widget.onOpenTxn == null
                      ? null
                      : () {
                          final target = linkedTxn;
                          Navigator.of(context).pop();
                          widget.onOpenTxn!(target);
                        },
                ),
              if (_txn.rowIndex > 0)
                _DetailRow(label: '账单行号', value: '第 ${_txn.rowIndex} 行'),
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
                    txn: member.id == _txn.id ? _txn : member,
                    account: widget.view.accounts
                        .where((item) => item.id == member.accountId)
                        .firstOrNull,
                    isCurrent: member.id == _txn.id,
                  ),
              ],
              if (_actions != null) ...[
                const Divider(height: 40),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('txn-delete'),
                    onPressed: _busy ? null : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('删除这笔流水'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '删除只影响本机账本，导入的账单原件不受影响。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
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

class _EditableDetailRow extends StatelessWidget {
  const _EditableDetailRow({
    required this.label,
    required this.value,
    required this.onTap,
    required this.editKey,
    this.hint,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Key editKey;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: editKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: _EditableRowBody(
        label: label,
        value: value,
        hint: hint,
        enabled: onTap != null,
        trailing: onTap == null
            ? null
            : Icon(
                Icons.edit_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
      ),
    );
  }
}

/// 账户行用下拉菜单选账户，菜单贴着字段展开，不再弹居中的对话框。
class _EditableAccountRow extends StatelessWidget {
  const _EditableAccountRow({
    required this.value,
    required this.hint,
    required this.accounts,
    required this.selectedId,
    required this.onSelected,
  });

  final String value;
  final String hint;
  final List<Account> accounts;
  final String selectedId;
  final Future<void> Function(String accountId)? onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final select = onSelected;
    final body = _EditableRowBody(
      label: '账户',
      value: value,
      hint: hint,
      enabled: select != null,
      trailing: select == null
          ? null
          : Icon(Icons.arrow_drop_down, size: 20, color: colors.primary),
    );
    if (select == null) return body;

    return PopupMenuButton<String>(
      key: const ValueKey('txn-edit-account'),
      tooltip: '修改账户',
      onSelected: select,
      itemBuilder: (context) => [
        for (final account in accounts)
          PopupMenuItem(
            value: account.id,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: account.id == selectedId
                      ? const Icon(Icons.check, size: 18)
                      : null,
                ),
                Expanded(child: Text(account.displayName)),
                if (!account.claimed)
                  Text(
                    '未注册',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
      ],
      child: body,
    );
  }
}

class _EditableRowBody extends StatelessWidget {
  const _EditableRowBody({
    required this.label,
    required this.value,
    required this.hint,
    required this.enabled,
    required this.trailing,
  });

  final String label;
  final String value;
  final String? hint;
  final bool enabled;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: enabled ? colors.primary : null,
                    decoration: enabled ? TextDecoration.underline : null,
                    decorationStyle: TextDecorationStyle.dotted,
                    decorationColor: colors.primary.withValues(alpha: 0.45),
                  ),
                ),
                if (hint != null)
                  Text(
                    hint!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 4),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _CounterpartyDialog extends StatefulWidget {
  const _CounterpartyDialog({required this.initial, required this.accounts});

  final String initial;
  final List<Account> accounts;

  @override
  State<_CounterpartyDialog> createState() => _CounterpartyDialogState();
}

class _CounterpartyDialogState extends State<_CounterpartyDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('编辑对方'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '对方',
              hintText: '输入商户、姓名或备注',
            ),
          ),
          if (widget.accounts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('或选择一个账户', style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final account in widget.accounts)
                  ActionChip(
                    label: Text(account.displayName),
                    onPressed: () => setState(() {
                      _controller.text = account.displayName;
                      _controller.selection = TextSelection.collapsed(
                        offset: _controller.text.length,
                      );
                    }),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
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
            child: Text(
              _layerLabel(txn.layer),
              style: theme.textTheme.labelSmall,
            ),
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

FlowKind? _manualFlowOf(FlowKind flow) => switch (flow) {
  FlowKind.expense => FlowKind.expense,
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  _ => null,
};

String _flowLabel(FlowKind flow) => switch (flow) {
  FlowKind.income => '收入',
  FlowKind.expense => '支出',
  FlowKind.transfer => '资金转移',
  FlowKind.investmentIn => '理财赎回',
  FlowKind.investmentOut => '理财申购',
  FlowKind.yieldIncome => '收益',
  FlowKind.adjustment => '余额校准',
  FlowKind.excluded => '不计入',
};

/// 资金转移的两端分别记支出与收入；中间过路腿只写「资金转移」。
String _txnFlowLabel(Txn txn) => switch (txn.flow) {
  FlowKind.transfer => switch (txn.statFlow) {
    FlowKind.expense => '资金转移（支出）',
    FlowKind.income => '资金转移（收入）',
    _ => '资金转移',
  },
  _ => _flowLabel(txn.flow),
};

String _statusLabel(TxnStatus status) => switch (status) {
  TxnStatus.ok => '正常',
  TxnStatus.pending => '待对方确认',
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
    'douyin' => '抖音',
    'taobao' => '淘宝',
    'idlefish' => '闲鱼',
    'pinduoduo' => '拼多多',
    'xiaohongshu' => '小红书',
    'ele' => '饿了么',
    'ctrip' => '携程',
    'rail12306' => '铁路12306',
    'bilibili' => '哔哩哔哩',
    'kuaishou' => '快手',
    'didi' => '滴滴出行',
    'dianping' => '大众点评',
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
