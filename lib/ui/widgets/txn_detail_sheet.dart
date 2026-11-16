import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/payment_path.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import 'category_picker_sheet.dart';
import 'source_badge.dart';
import 'transfer_mark_dialog.dart';
import 'txn_day_section.dart';

/// 详情弹层里的写操作。调用方已经绑定好当前流水。
typedef _TransferPerspective = ({String accountId, String name, Txn txn});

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
  Future<void> Function({String? title, int? amountCents, String? description})
  setDetails,
  Future<void> Function(String? categoryId) setCategory,
  Future<void> Function() delete,
  void Function()? onChanged,
});

/// 垫付动作。调用方把 usecase 绑到这里，详情弹层只负责收集参数。
final class AdvanceActions {
  const AdvanceActions({
    required this.markReimbursable,
    required this.markClaimed,
    required this.settle,
    required this.writeOff,
    required this.cancel,
  });

  final Future<void> Function({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
  })
  markReimbursable;
  final Future<void> Function(String borrowId) markClaimed;
  final Future<void> Function({
    required String borrowId,
    required int amountCents,
    String? txnId,
  })
  settle;
  final Future<void> Function({
    required String borrowId,
    required int amountCents,
    String? categoryId,
  })
  writeOff;
  final Future<void> Function(String borrowId) cancel;
}

/// 一笔流水的全部可见信息，以及它在同一次支付里的其他记录。
/// 传入 [actions] 时账户、收支、对方可改，底部出现删除入口。
Future<void> showTxnDetailSheet(
  BuildContext context, {
  required Txn txn,
  required LedgerView view,
  TransferGroup? transferGroup,
  List<Txn> transferMembers = const [],
  TxnDetailActions? actions,
  TxnDetailActions Function(Txn txn)? actionsFor,
  AdvanceActions? advanceActions,
  void Function(Txn txn)? onOpenTxn,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _TxnDetailSheet(
      txn: txn,
      view: view,
      transferGroup: transferGroup,
      transferMembers: transferMembers,
      actions: actions,
      actionsFor: actionsFor,
      advanceActions: advanceActions,
      onOpenTxn: onOpenTxn,
    ),
  );
}

class _TxnDetailSheet extends StatefulWidget {
  const _TxnDetailSheet({
    required this.txn,
    required this.view,
    this.transferGroup,
    this.transferMembers = const [],
    this.actions,
    this.actionsFor,
    this.advanceActions,
    this.onOpenTxn,
  });

  final Txn txn;
  final LedgerView view;

  /// 这笔流水属于一笔已配对的资金转移时，把整组一起展示。
  final TransferGroup? transferGroup;
  final List<Txn> transferMembers;
  final TxnDetailActions? actions;

  /// 按当前视角流水绑定写操作；切换转账的另一侧后仍然改这一侧。
  final TxnDetailActions Function(Txn txn)? actionsFor;
  final AdvanceActions? advanceActions;
  final void Function(Txn txn)? onOpenTxn;

  @override
  State<_TxnDetailSheet> createState() => _TxnDetailSheetState();
}

class _TxnDetailSheetState extends State<_TxnDetailSheet> {
  late Txn _txn = widget.txn;
  bool _busy = false;
  bool _editing = false;

  /// 用户把这一侧的收支从「资金转移」改成支出 / 收入 / 不计入后，
  /// 这条流水已经不属于原来的转账组，双方区块也随之收起。
  bool _leftTransfer = false;
  late final TextEditingController _titleController = TextEditingController(
    text: _txn.displayTitle,
  );
  late final TextEditingController _amountController = TextEditingController(
    text: Money(_txn.amountCents).toString(),
  );
  late final TextEditingController _descriptionController =
      TextEditingController(text: _txn.description);

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _startEditing() {
    _titleController.text = _txn.displayTitle;
    _amountController.text = Money(_txn.amountCents).toString();
    _descriptionController.text = _txn.description;
    setState(() => _editing = true);
  }

  Future<void> _saveEdits() async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final title = _titleController.text.trim();
    final amount = Money.tryParse(_amountController.text);
    if (amount == null || amount.cents <= 0) {
      _message('金额需要大于 0');
      return;
    }
    final description = _descriptionController.text.trim();
    final titleChanged = title != _txn.displayTitle;
    final amountChanged = amount.cents != _txn.amountCents;
    final descriptionChanged = description != _txn.description;
    if (!titleChanged && !amountChanged && !descriptionChanged) {
      setState(() => _editing = false);
      return;
    }

    setState(() => _busy = true);
    try {
      await actions.setDetails(
        title: titleChanged ? title : null,
        amountCents: amountChanged ? amount.cents : null,
        description: descriptionChanged ? description : null,
      );
      if (!mounted) return;
      setState(() {
        _txn = _txn.copyWith(
          title: titleChanged ? title : null,
          amountCents: amountChanged ? amount.cents : null,
          description: descriptionChanged ? description : null,
        );
        _editing = false;
      });
      actions.onChanged?.call();
      _message('已保存修改');
    } catch (error) {
      if (mounted) _message('保存修改失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 本次弹层里刚保存的资金转移设置。父视图刷新前，再次打开对话框时
  /// 先用它回填，避免看起来像没保存。
  TransferMarkInput? _lastTransfer;

  TxnDetailActions? get _actions =>
      widget.actionsFor?.call(_txn) ?? widget.actions;

  /// 资金转移的标题就是视角切换：点另一个账户，整张详情切到那一侧。
  void _selectPerspective(Txn txn) {
    if (txn.id == _txn.id || _busy) return;
    setState(() {
      _txn = txn;
      _editing = false;
      _leftTransfer = false;
      _lastTransfer = null;
    });
  }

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
        _leftTransfer =
            _leftTransfer ||
            (_txn.flow == FlowKind.transfer && flow != FlowKind.transfer);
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

  Future<void> _pickAccount() async {
    if (_actions == null || _busy) return;
    final accounts = widget.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text('修改账户', style: theme.textTheme.titleMedium),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in accounts)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                          ),
                          title: Text(item.displayName),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!item.claimed)
                                Text(
                                  '未注册',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              if (item.id == _txn.accountId) ...[
                                const SizedBox(width: 8),
                                const Icon(Icons.check, size: 20),
                              ],
                            ],
                          ),
                          onTap: () => Navigator.of(sheetContext).pop(item.id),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || picked == _txn.accountId) return;
    await _setAccount(picked);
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
      _message('账户已改为「${account?.displayName ?? accountId}」');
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
      _message(text.isEmpty ? '已清空对方' : '对方已改为「$text」');
    } catch (error) {
      if (mounted) _message('编辑对方失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFlow() async {
    if (_actions == null) return;
    final current = _manualFlowOf(_txn.flow);
    final picked = await showModalBottomSheet<FlowKind>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text('修改收支', style: theme.textTheme.titleMedium),
              ),
              for (final flow in const [
                FlowKind.expense,
                FlowKind.income,
                FlowKind.excluded,
                FlowKind.transfer,
              ])
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  title: Text(_flowLabel(flow)),
                  trailing: current == flow ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.of(context).pop(flow),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (picked == FlowKind.transfer) {
      await _markTransfer();
    } else if (picked != null && picked != _txn.flow) {
      await _setFlow(picked);
    }
  }

  Future<void> _pickCategory() async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final kind = switch (_txn.flow) {
      FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
      _ => CategoryKind.expense,
    };
    final choice = await showCategoryPicker(
      context,
      tree: widget.view.categories,
      kind: kind,
      selectedId: _txn.categoryId,
    );
    if (choice == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await actions.setCategory(choice.clear ? null : choice.id);
      if (!mounted) return;
      final path = widget.view.categories.pathOf(choice.id);
      setState(() {
        _txn = _txn.copyWith(
          categoryId: choice.clear ? null : choice.id,
          clearCategory: choice.clear,
          categoryPath: path,
          categorySource: CategorySource.user,
        );
      });
      actions.onChanged?.call();
      _message(choice.clear ? '已设为未分类' : '类目已改为「$path」');
    } catch (error) {
      if (mounted) _message('修改类目失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Borrow? get _advance {
    final id = _txn.advanceId;
    if (id == null || id.isEmpty) return null;
    return widget.view.borrows.where((borrow) => borrow.id == id).firstOrNull;
  }

  String _categoryLabel() {
    final path = widget.view.categories.pathOf(_txn.categoryId);
    if (path == null) return '未分类';
    return widget.view.categories.isArchived(_txn.categoryId)
        ? '$path（已停用）'
        : path;
  }

  Future<void> _markReimbursable() async {
    final actions = widget.advanceActions;
    final txnActions = _actions;
    if (actions == null || _busy) return;
    final party = TextEditingController();
    final reason = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('标记为可报销垫付'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: party,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '报销对象',
                hintText: '公司 / 保险 / 项目名称',
              ),
            ),
            TextField(
              controller: reason,
              decoration: const InputDecoration(
                labelText: '备注',
                hintText: '可选',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '垫付期间不计消费支出；到账后也不计收入；未报部分核销时才计支出。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('标记'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await actions.markReimbursable(
        txnId: _txn.id,
        externalParty: party.text.trim(),
        reason: reason.text.trim(),
      );
      txnActions?.onChanged?.call();
      if (!mounted) return;
      _message('已标记为可报销垫付');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('标记垫付失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markClaimed() async {
    final actions = widget.advanceActions;
    final advance = _advance;
    if (actions == null || advance == null || _busy) return;
    setState(() => _busy = true);
    try {
      await actions.markClaimed(advance.id);
      _actions?.onChanged?.call();
      if (!mounted) return;
      _message('已标记为待报销');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('标记待报销失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settleAdvance() async {
    final actions = widget.advanceActions;
    final advance = _advance;
    if (actions == null || advance == null || _busy) return;
    final amount = TextEditingController(
      text: Money(advance.outstandingCents).toString(),
    );
    String? linkedId;
    final inflowCandidates =
        widget.view.txns
            .where(
              (txn) =>
                  txn.direction == Direction.inflow &&
                  txn.advanceId == null &&
                  txn.amountCents <= advance.outstandingCents,
            )
            .toList()
          ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('报销到账'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '到账金额（元）',
                  prefixText: '¥ ',
                ),
              ),
              if (inflowCandidates.isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('关联已有入账'),
                  subtitle: Text(
                    linkedId == null ? '未关联，将补一条「报销到账」流水' : '已选一笔入账',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final picked = await showModalBottomSheet<String>(
                      context: dialogContext,
                      showDragHandle: true,
                      builder: (sheetContext) => SafeArea(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            ListTile(
                              title: const Text('不关联，补虚拟到账流水'),
                              onTap: () => Navigator.of(sheetContext).pop(''),
                            ),
                            for (final txn in inflowCandidates.take(20))
                              ListTile(
                                title: Text(txn.displayTitle),
                                subtitle: Text(
                                  '${_dateTimeText(txn.occurredAt)} · ¥ ${Money(txn.amountCents)}',
                                ),
                                onTap: () =>
                                    Navigator.of(sheetContext).pop(txn.id),
                              ),
                          ],
                        ),
                      ),
                    );
                    if (picked == null) return;
                    setDialogState(() {
                      linkedId = picked.isEmpty ? null : picked;
                      if (linkedId != null) {
                        final txn = inflowCandidates.firstWhere(
                          (item) => item.id == linkedId,
                        );
                        amount.text = Money(txn.amountCents).toString();
                      }
                    });
                  },
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确认'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final cents = Money.tryParse(amount.text)?.cents;
    if (cents == null || cents <= 0) {
      _message('到账金额需要大于 0');
      return;
    }
    setState(() => _busy = true);
    try {
      await actions.settle(
        borrowId: advance.id,
        amountCents: cents,
        txnId: linkedId,
      );
      _actions?.onChanged?.call();
      if (!mounted) return;
      _message('已记录报销到账');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('记录到账失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _writeOffAdvance() async {
    final actions = widget.advanceActions;
    final advance = _advance;
    if (actions == null || advance == null || _busy) return;
    final amount = TextEditingController(
      text: Money(advance.outstandingCents).toString(),
    );
    String? categoryId = _txn.categoryId;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('核销未报部分'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '核销金额（元）',
                  prefixText: '¥ ',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('计入类目'),
                subtitle: Text(
                  widget.view.categories.pathOf(categoryId) ?? '未分类',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final choice = await showCategoryPicker(
                    dialogContext,
                    tree: widget.view.categories,
                    kind: CategoryKind.expense,
                    selectedId: categoryId,
                  );
                  if (choice == null) return;
                  setDialogState(
                    () => categoryId = choice.clear ? null : choice.id,
                  );
                },
              ),
              Text(
                '核销不改账户余额，只在核销月份计一笔支出。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('核销'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final cents = Money.tryParse(amount.text)?.cents;
    if (cents == null || cents <= 0) {
      _message('核销金额需要大于 0');
      return;
    }
    setState(() => _busy = true);
    try {
      await actions.writeOff(
        borrowId: advance.id,
        amountCents: cents,
        categoryId: categoryId,
      );
      _actions?.onChanged?.call();
      if (!mounted) return;
      _message('已核销垫付');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('核销失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelAdvance() async {
    final actions = widget.advanceActions;
    final advance = _advance;
    if (actions == null || advance == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('取消垫付标记？'),
        content: const Text('原始支出会恢复为普通支出，按原月份计入。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('取消垫付'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await actions.cancel(advance.id);
      _actions?.onChanged?.call();
      if (!mounted) return;
      _message('已取消垫付标记');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('取消垫付失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editCounterparty() async {
    if (_actions == null) return;
    final accounts = widget.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) =>
          _CounterpartySheet(initial: _txn.counterparty, accounts: accounts),
    );
    if (picked != null) await _setCounterparty(picked);
  }

  Future<void> _delete() async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final isTransfer = widget.transferMembers.length > 1 && !_leftTransfer;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isTransfer ? '删除这笔资金转移？' : '删除这笔流水？'),
        content: Text(
          isTransfer
              ? '转出与转入两侧会一起删除，原账单不受影响。'
              : '${_titleOf(_txn)} · ${txnAmountText(_txn)}\n'
                    '删除后不可恢复，原账单不受影响。',
        ),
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

  Widget _advanceSection(BuildContext context, ThemeData theme) {
    final advance = _advance!;
    final colors = theme.colorScheme;
    final external = advance.toAccountId == null;
    final origin = widget.view.txns
        .where(
          (txn) =>
              txn.advanceId == advance.id &&
              txn.advanceRole == AdvanceRole.origin,
        )
        .firstOrNull;
    final canAct = widget.advanceActions != null && !_busy;
    final canClaim =
        canAct &&
        external &&
        advance.advanceKind == AdvanceKind.reimbursement &&
        advance.claimStatus != AdvanceClaimStatus.pending &&
        !advance.isSettled;
    final canSettle =
        canAct &&
        external &&
        advance.advanceKind == AdvanceKind.reimbursement &&
        !advance.isSettled;
    final canWriteOff = canAct && external && !advance.isSettled;
    final canCancel =
        canAct && advance.repaidCents == 0 && advance.writtenOffCents == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 28),
        Row(
          children: [
            Text(
              advanceKindLabel(advance.advanceKind),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(width: 8),
            Chip(
              label: Text(
                advanceStateLabel(advance.advanceKind, advance.state),
              ),
              labelStyle: theme.textTheme.labelSmall,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const Spacer(),
            Text(
              '未结 ¥ ${Money(advance.outstandingCents)}',
              style: theme.textTheme.labelLarge?.copyWith(
                color: advance.outstandingCents > 0
                    ? colors.tertiary
                    : colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [
            '垫付 ¥ ${Money(advance.amountCents)}',
            if (advance.repaidCents > 0) '已结 ¥ ${Money(advance.repaidCents)}',
            if (advance.writtenOffCents > 0)
              '核销 ¥ ${Money(advance.writtenOffCents)}',
            if (advance.externalParty?.trim().isNotEmpty ?? false)
              '对象 ${advance.externalParty!.trim()}',
            if (advance.dueAt != null) '约定 ${_dateTimeText(advance.dueAt!)}',
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
        if (canClaim || canSettle || canWriteOff || canCancel) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (canClaim)
                OutlinedButton(
                  key: const ValueKey('advance-claim'),
                  onPressed: _markClaimed,
                  child: const Text('标记待报销'),
                ),
              if (canSettle)
                FilledButton.tonal(
                  key: const ValueKey('advance-settle'),
                  onPressed: _settleAdvance,
                  child: const Text('报销到账'),
                ),
              if (canWriteOff)
                OutlinedButton(
                  key: const ValueKey('advance-write-off'),
                  onPressed: _writeOffAdvance,
                  child: const Text('核销未结'),
                ),
              if (canCancel)
                TextButton(
                  key: const ValueKey('advance-cancel'),
                  onPressed: _cancelAdvance,
                  child: const Text('取消垫付'),
                ),
            ],
          ),
        ] else if (!external) ...[
          const SizedBox(height: 4),
          Text('内部垫付在账户页用资金转移补回。', style: theme.textTheme.bodySmall),
        ],
        if (origin != null &&
            origin.id != _txn.id &&
            widget.onOpenTxn != null) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () {
              final open = widget.onOpenTxn;
              Navigator.of(context).pop();
              open!(origin);
            },
            icon: const Icon(Icons.link, size: 16),
            label: const Text('查看原始支出'),
          ),
        ],
      ],
    );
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
    final sourceLabel = fullSourcesLabel(_txn.sources);
    final externalId = _txn.externalId?.trim() ?? '';
    final hasChannel = _txn.channel?.trim().isNotEmpty ?? false;
    final isTransfer = widget.transferMembers.length > 1 && !_leftTransfer;
    final transferMembers = widget.transferGroup == null
        ? widget.transferMembers
        : orderTransferMembers(widget.transferGroup!, widget.transferMembers);
    final perspectives = <_TransferPerspective>[];
    if (isTransfer) {
      final seen = <String>{};
      for (final member in transferMembers) {
        if (!seen.add(member.accountId)) continue;
        final name =
            widget.view.accounts
                .where((item) => item.id == member.accountId)
                .firstOrNull
                ?.displayName ??
            member.accountId.replaceFirst('acct:', '');
        perspectives.add((
          accountId: member.accountId,
          name: name,
          txn: member,
        ));
      }
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        isTransfer ? '资金转移详情' : '流水详情',
                        style: theme.textTheme.labelLarge,
                      ),
                      const Spacer(),
                      if (_txn.status != TxnStatus.ok)
                        _StatusPill(
                          label: _statusLabel(_txn.status),
                          color: _txn.status == TxnStatus.pending
                              ? colors.tertiary
                              : colors.error,
                        ),
                      if (_actions != null) ...[
                        const SizedBox(width: 4),
                        TextButton(
                          key: const ValueKey('txn-edit-toggle'),
                          onPressed: _busy
                              ? null
                              : _editing
                              ? _saveEdits
                              : _startEditing,
                          child: Text(_editing ? '完成' : '编辑'),
                        ),
                      ],
                    ],
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (platforms.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final platform in platforms)
                            _PlatformPill(
                              label: txnPlatformLabel(platform),
                              color: txnPlatformColor(
                                platform,
                                colors,
                                context.ledgerBrands,
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    if (_editing)
                      TextField(
                        key: const ValueKey('txn-edit-title'),
                        controller: _titleController,
                        style: theme.textTheme.titleLarge,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '标题',
                          hintText: '这笔流水的标题',
                        ),
                      )
                    else if (perspectives.isNotEmpty)
                      _TransferTitleTabs(
                        perspectives: perspectives,
                        currentAccountId: _txn.accountId,
                        enabled: !_busy,
                        onSelect: _selectPerspective,
                      )
                    else
                      Text(_titleOf(_txn), style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    if (_editing)
                      TextField(
                        key: const ValueKey('txn-edit-amount'),
                        controller: _amountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: ledgerMoneyStyle(
                          context,
                          size: 34,
                          color: txnAmountColor(_txn, colors),
                        ),
                        decoration: const InputDecoration(
                          labelText: '金额（元）',
                          hintText: '例如 12.50',
                          prefixText: '¥ ',
                        ),
                      )
                    else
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
                      _dateTimeText(_txn.occurredAt),
                      style: theme.textTheme.bodySmall,
                    ),
                    if (_txn.isAccountUnread) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 14,
                            color: colors.tertiary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '账户未识别，暂按默认账户显示',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.tertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const Divider(height: 32),
                    IgnorePointer(
                      ignoring: _busy,
                      child: Column(
                        children: [
                          _EditableDetailRow(
                            label: '账户',
                            value: accountName,
                            onTap: _editing ? _pickAccount : null,
                            editKey: const ValueKey('txn-edit-account'),
                          ),
                          _EditableDetailRow(
                            label: '收支',
                            value: _txnFlowLabel(_txn),
                            onTap: _editing ? _pickFlow : null,
                            editKey: const ValueKey('txn-edit-flow'),
                          ),
                          if (_txn.flow == FlowKind.expense ||
                              _txn.advanceRole != AdvanceRole.none)
                            _EditableDetailRow(
                              label: '账单类型',
                              value: _advanceTypeLabel(_txn),
                              onTap:
                                  _txn.advanceId == null &&
                                      _txn.flow == FlowKind.expense &&
                                      widget.advanceActions != null &&
                                      !_busy
                                  ? _markReimbursable
                                  : null,
                              editKey: const ValueKey('txn-edit-advance'),
                            ),
                          _EditableDetailRow(
                            label: '类目',
                            value: _categoryLabel(),
                            onTap: _editing ? _pickCategory : null,
                            editKey: const ValueKey('txn-edit-category'),
                          ),
                          if (_editing || _txn.counterparty.trim().isNotEmpty)
                            _EditableDetailRow(
                              label: '对方',
                              value: _txn.counterparty.trim().isEmpty
                                  ? '添加对方'
                                  : _txn.counterparty,
                              onTap: _editing ? _editCounterparty : null,
                              editKey: const ValueKey('txn-edit-counterparty'),
                            ),
                          if (_editing)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: TextField(
                                key: const ValueKey('txn-edit-description'),
                                controller: _descriptionController,
                                minLines: 1,
                                maxLines: 3,
                                decoration: const InputDecoration(
                                  labelText: '说明',
                                  hintText: '可选',
                                ),
                              ),
                            )
                          else if (_txn.description.trim().isNotEmpty)
                            _DetailRow(label: '说明', value: _txn.description),
                        ],
                      ),
                    ),
                    if (_advance != null) _advanceSection(context, theme),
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
                          onTap:
                              widget.onOpenTxn == null || member.id == _txn.id
                              ? null
                              : () {
                                  final open = widget.onOpenTxn;
                                  Navigator.of(context).pop();
                                  open!(member);
                                },
                        ),
                    ],
                    const Divider(height: 32),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text('更多信息', style: theme.textTheme.bodyMedium),
                    ),
                    const SizedBox(height: 4),
                    if (sourceLabel.isNotEmpty)
                      _DetailRow(label: '来源', value: sourceLabel),
                    if ((_txn.billCategoryHint?.trim() ?? '').isNotEmpty)
                      _DetailRow(
                        label: '账单分类',
                        value: _txn.billCategoryHint!.trim(),
                      ),
                    if (_txn.categorySource != CategorySource.none)
                      _DetailRow(
                        label: '归类来源',
                        value: categorySourceLabel(_txn.categorySource),
                      ),
                    if (externalId.isNotEmpty)
                      _DetailRow(label: '单号', value: externalId),

                    if (hasChannel)
                      _DetailRow(
                        label: '渠道',
                        value: _channelLabel(_txn.channel),
                      ),
                    if (_txn.rowIndex > 0)
                      _DetailRow(label: '账单行号', value: '第 ${_txn.rowIndex} 行'),
                  ],
                ),
              ),
            ),
            if (_actions != null &&
                _txn.advanceRole != AdvanceRole.settlement &&
                _txn.advanceRole != AdvanceRole.writeOff)
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                child: OutlinedButton.icon(
                  key: const ValueKey('txn-delete'),
                  onPressed: _busy ? null : _delete,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(isTransfer ? '删除这笔资金转移' : '删除这笔流水'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.error,
                  ),
                ),
              ),
          ],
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
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Key editKey;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      child: InkWell(
        key: editKey,
        onTap: onTap,
        borderRadius: context.ledgerShapes.smallRadius,
        child: _EditableRowBody(
          label: label,
          value: value,
          enabled: onTap != null,
          trailing: onTap == null
              ? null
              : Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
        ),
      ),
    );
  }
}

class _EditableRowBody extends StatelessWidget {
  const _EditableRowBody({
    required this.label,
    required this.value,
    required this.enabled,
    required this.trailing,
  });

  final String label;
  final String value;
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
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: enabled ? colors.primary : null,
                decoration: enabled ? TextDecoration.underline : null,
                decorationStyle: TextDecorationStyle.dotted,
                decorationColor: colors.primary.withValues(alpha: 0.45),
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 4), trailing!],
        ],
      ),
    );
  }
}

class _CounterpartySheet extends StatefulWidget {
  const _CounterpartySheet({required this.initial, required this.accounts});

  final String initial;
  final List<Account> accounts;

  @override
  State<_CounterpartySheet> createState() => _CounterpartySheetState();
}

class _CounterpartySheetState extends State<_CounterpartySheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pick(Account account) {
    setState(() {
      _controller.text = account.displayName;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final insets = MediaQuery.viewInsetsOf(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: insets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('对方', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                autofocus: true,
                decoration: const InputDecoration(hintText: '输入商户、姓名或备注'),
              ),
              if (widget.accounts.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('或从账户选择', style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.accounts.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final account = widget.accounts[index];
                      return ActionChip(
                        label: Text(account.displayName),
                        onPressed: () => _pick(account),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(_controller.text),
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 资金转移的标题：账户 A → 账户 B 像两个页签，当前视角用主色和底线强调。
class _TransferTitleTabs extends StatelessWidget {
  const _TransferTitleTabs({
    required this.perspectives,
    required this.currentAccountId,
    required this.enabled,
    required this.onSelect,
  });

  final List<_TransferPerspective> perspectives;
  final String currentAccountId;
  final bool enabled;
  final void Function(Txn txn) onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        for (var i = 0; i < perspectives.length; i++) ...[
          if (i > 0)
            Icon(Icons.arrow_forward, size: 18, color: colors.onSurfaceVariant),
          _tab(context, perspectives[i]),
        ],
      ],
    );
  }

  Widget _tab(BuildContext context, _TransferPerspective perspective) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = perspective.accountId == currentAccountId;
    return Semantics(
      button: true,
      selected: active,
      child: InkWell(
        key: ValueKey('transfer-tab-${perspective.accountId}'),
        onTap: !enabled || active ? null : () => onSelect(perspective.txn),
        borderRadius: context.ledgerShapes.circular(4),
        child: Container(
          padding: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active ? colors.primary : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.4,
            ),
            child: Text(
              perspective.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                color: active ? colors.primary : colors.onSurfaceVariant,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RelatedTxnRow extends StatelessWidget {
  const _RelatedTxnRow({
    required this.txn,
    required this.account,
    required this.isCurrent,
    this.onTap,
  });

  final Txn txn;
  final Account? account;
  final bool isCurrent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final row = Padding(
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
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right, size: 16, color: colors.onSurfaceVariant),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: context.ledgerShapes.smallRadius,
        child: row,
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
        borderRadius: context.ledgerShapes.circular(4),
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
        borderRadius: context.ledgerShapes.circular(4),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

String _titleOf(Txn txn) {
  final title = txn.displayTitle;
  return title.isEmpty ? '无对方信息' : title;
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

String _advanceTypeLabel(Txn txn) {
  final kind = txn.advanceKind ?? AdvanceKind.reimbursement;
  return switch (txn.advanceRole) {
    AdvanceRole.origin =>
      '${advanceKindLabel(kind)} · ${advanceStateLabel(kind, txn.advanceState)}',
    AdvanceRole.settlement => '报销到账',
    AdvanceRole.writeOff => '核销垫付',
    AdvanceRole.none => '普通支出',
  };
}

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
  PathState.complete => '齐全',
  PathState.missingOrder => '缺平台订单',
  PathState.missingPayment => '缺支付记录',
  PathState.missingLeg => '缺资金扣款',
  PathState.ambiguous => '待确认',
};

String _dateTimeText(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}';
}
