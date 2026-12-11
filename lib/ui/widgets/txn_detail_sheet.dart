import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/payment_path.dart';
import '../../domain/model/planning.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_picker.dart';
import 'account_visuals.dart';
import 'category_grid.dart';
import 'entry_mode_selector.dart';
import 'ledger_backdrop.dart';
import 'party_picker.dart';
import 'recurring_params_dialog.dart';
import 'source_badge.dart';
import 'transfer_mark_dialog.dart';
import 'txn_day_section.dart';
import 'txn_visuals.dart';
import './ledger_list_tile.dart';

/// 详情弹层里的写操作。调用方已经绑定好当前流水。
typedef _TransferPerspective = ({String accountId, String name, Txn txn});

/// 周期记法弹层里的选项。
enum _RecurringChoice { period, installment, edit, stop }

const double _detailCardInset = 16;
const double _detailCardLabelWidth = 48;
const double _detailSectionGap = 32;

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
    required this.markPayable,
    required this.settle,
    required this.close,
    required this.cancel,
    this.createParty,
  });

  final Future<void> Function({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
  })
  markReimbursable;
  final Future<void> Function({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
  })
  markPayable;
  final Future<void> Function({
    required String borrowId,
    required int amountCents,
    String? txnId,
  })
  settle;
  final Future<void> Function(String borrowId) close;
  final Future<void> Function(String borrowId) cancel;

  /// 选择器里临时新建的对象，先存成可复用名称再标记垫付。
  final Future<void> Function(String name)? createParty;
}

/// 一笔流水的全部可见信息，以及它在同一次支付里的其他记录。
/// 传入 [actions] 时账户、收支、对方可改，底部出现删除入口。
/// 传入 [recurringActions] 时底部出现周期记法，可把流水展开成周期 / 分期。
Future<void> showTxnDetailSheet(
  BuildContext context, {
  required Txn txn,
  required LedgerView view,
  TransferGroup? transferGroup,
  List<Txn> transferMembers = const [],
  TxnDetailActions? actions,
  TxnDetailActions Function(Txn txn)? actionsFor,
  AdvanceActions? advanceActions,
  RecurringActions? recurringActions,
  void Function(Txn txn)? onOpenTxn,
}) {
  final pageTheme = ledgerPageThemeOf(context);
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (_) {
        final page = _TxnDetailSheet(
          txn: txn,
          view: view,
          transferGroup: transferGroup,
          transferMembers: transferMembers,
          actions: actions,
          actionsFor: actionsFor,
          advanceActions: advanceActions,
          recurringActions: recurringActions,
          onOpenTxn: onOpenTxn,
        );
        return pageTheme == null
            ? page
            : Theme(
                data: pageTheme,
                child: LedgerBackdrop(child: page),
              );
      },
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
    this.recurringActions,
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
  final RecurringActions? recurringActions;
  final void Function(Txn txn)? onOpenTxn;

  @override
  State<_TxnDetailSheet> createState() => _TxnDetailSheetState();
}

class _TxnDetailSheetState extends State<_TxnDetailSheet> {
  late Txn _txn = widget.txn;
  bool _busy = false;

  /// 这条流水已经挂的周期规则版本；null 表示一次性。
  /// 创建 / 修改 / 停止后先在本地同步，弹层关闭后由调用方统一刷新。
  String? _recurringRuleId;
  RecurringRuleVersion? _recurringVersion;

  /// 用户把这一侧的收支从「资金转移」改成支出 / 收入 / 不计入后，
  /// 这条流水已经不属于原来的转账组，双方区块也随之收起。
  bool _leftTransfer = false;

  @override
  void initState() {
    super.initState();
    final rule = widget.recurringActions?.ruleOf?.call(widget.txn);
    if (rule != null && rule.stoppedFrom == null) {
      _recurringRuleId = rule.id;
      _recurringVersion = rule.versionAt(widget.txn.occurredAt);
    }
  }

  /// 周期记法只给普通收支与资金转移：垫付 / 借出的周期归往来的分期计划管，
  /// 不计入的流水没有对应的计划类型。
  bool get _canRecur {
    if (widget.recurringActions == null) return false;
    if (_advance != null) return false;
    final kind = planKindOfTxnFlow(_txn.flow);
    if (kind == null) return false;
    // 转移要从整组拿转出与转入账户；组不存在时组不成转移。
    if (kind == PlanKind.transfer && widget.transferGroup == null) return false;
    return true;
  }
  Future<void> _saveDetails({
    String? title,
    int? amountCents,
    String? description,
  }) async {
    final actions = _actions;
    if (actions == null || _busy) return;
    setState(() => _busy = true);
    try {
      await actions.setDetails(
        title: title,
        amountCents: amountCents,
        description: description,
      );
      if (!mounted) return;
      setState(() {
        _txn = _txn.copyWith(
          title: title,
          amountCents: amountCents,
          description: description,
        );
      });
      actions.onChanged?.call();
      _message('已保存修改');
    } catch (error) {
      if (mounted) _message('保存修改失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editTitle() async {
    final value = await _showTextFieldSheet(
      title: '修改标题',
      label: '标题',
      initial: _txn.displayTitle,
      hint: '这笔流水的标题',
    );
    if (value == null || value == _txn.displayTitle) return;
    await _saveDetails(title: value);
  }

  Future<void> _editAmount() async {
    final value = await _showTextFieldSheet(
      title: '修改金额',
      label: '金额（元）',
      initial: Money(_txn.amountCents).toString(),
      hint: '例如 12.50',
      prefixText: '¥ ',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
    );
    if (value == null) return;
    final amount = Money.tryParse(value);
    if (amount == null || amount.cents <= 0) {
      _message('金额需要大于 0');
      return;
    }
    if (amount.cents == _txn.amountCents) return;
    await _saveDetails(amountCents: amount.cents);
  }

  Future<void> _editDescription() async {
    final value = await _showTextFieldSheet(
      title: '修改说明',
      label: '说明',
      initial: _txn.description,
      hint: '可选',
      minLines: 3,
      maxLines: 5,
    );
    if (value == null || value == _txn.description) return;
    await _saveDetails(description: value);
  }

  Future<String?> _showTextFieldSheet({
    required String title,
    required String label,
    required String initial,
    required String hint,
    String? prefixText,
    TextInputType? keyboardType,
    int minLines = 1,
    int maxLines = 1,
  }) {
    return showLedgerModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _SingleFieldEditSheet(
        title: title,
        label: label,
        initial: initial,
        hint: hint,
        prefixText: prefixText,
        keyboardType: keyboardType,
        minLines: minLines,
        maxLines: maxLines,
      ),
    );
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

  Future<void> _openClassification() async {
    final actions = _actions;
    if (actions == null || _busy) return;
    final choice = await showLedgerModalBottomSheet<_ClassificationChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _ClassificationSheet(
        tree: widget.view.categories,
        initialFlow: _editableFlowOf(_txn.flow),
        initialCategoryId: _txn.categoryId,
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.action == _ClassificationAction.transfer) {
      if (_txn.flow != FlowKind.transfer) await _markTransfer();
      return;
    }
    if (choice.action == _ClassificationAction.receivable ||
        choice.action == _ClassificationAction.payable) {
      if (_txn.flow != choice.flow) {
        await _setFlow(choice.flow);
        if (!mounted || _txn.flow != choice.flow) return;
      }
      await _markAdvance(
        payable: choice.action == _ClassificationAction.payable,
      );
      return;
    }
    final flowChanged = _manualFlowOf(_txn.flow) != choice.flow;
    if (flowChanged) {
      await _setFlow(choice.flow);
      if (!mounted) return;
    }
    final categoryChanged =
        choice.categoryId != _txn.categoryId ||
        (choice.categoryId == null &&
            choice.clearCategory &&
            _txn.categoryId != null);
    if (categoryChanged) {
      await _setCategoryChoice(
        choice.categoryId,
        clear: choice.categoryId == null,
      );
    }
  }

  Future<void> _setCategoryChoice(
    String? categoryId, {
    required bool clear,
  }) async {
    final actions = _actions;
    if (actions == null || _busy) return;
    setState(() => _busy = true);
    try {
      await actions.setCategory(clear ? null : categoryId);
      if (!mounted) return;
      final path = widget.view.categories.pathOf(categoryId);
      setState(() {
        _txn = _txn.copyWith(
          categoryId: categoryId,
          clearCategory: clear,
          categoryPath: path,
          categorySource: CategorySource.user,
        );
      });
      actions.onChanged?.call();
      _message(clear ? '已设为未分类' : '分类已改为「$path」');
    } catch (error) {
      if (mounted) _message('修改分类失败：$error');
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

  Future<void> _markAdvance({required bool payable}) async {
    final actions = widget.advanceActions;
    final txnActions = _actions;
    if (actions == null || _busy) return;
    final selection = await showPartyPicker(context, view: widget.view);
    if (selection == null || !mounted) return;
    final reason = TextEditingController();
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(payable ? '标记为待还' : '标记为可报销垫付'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LedgerListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                payable
                    ? Icons.assignment_return_outlined
                    : Icons.badge_outlined,
              ),
              title: Text(payable ? '还款对象' : '报销对象'),
              subtitle: Text(selection.name),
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
              payable
                  ? '借入期间不计收入；还款时也不计支出。'
                  : '垫付期间不计消费支出；收回时也不计收入；结束垫付时未收回部分才计为个人支出。',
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
      if (selection.isNew) {
        await actions.createParty?.call(selection.name);
      }
      if (payable) {
        await actions.markPayable(
          txnId: _txn.id,
          externalParty: selection.name,
          reason: reason.text.trim(),
        );
      } else {
        await actions.markReimbursable(
          txnId: _txn.id,
          externalParty: selection.name,
          reason: reason.text.trim(),
        );
      }
      txnActions?.onChanged?.call();
      if (!mounted) return;
      _message(payable ? '已标记为待还' : '已标记为可报销垫付');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('${payable ? '标记待还' : '标记垫付'}失败：$error');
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

    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('记一笔收回'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '收回金额（元）',
                  prefixText: '¥ ',
                ),
              ),
              if (inflowCandidates.isNotEmpty)
                LedgerListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('关联已有入账'),
                  subtitle: Text(
                    linkedId == null ? '未关联，将补一条「收回」流水' : '已选一笔入账',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final picked = await showLedgerModalBottomSheet<String>(
                      context: dialogContext,
                      showDragHandle: true,
                      builder: (sheetContext) => SafeArea(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            LedgerListTile(
                              title: const Text('不关联，补一条收回流水'),
                              onTap: () => Navigator.of(sheetContext).pop(''),
                            ),
                            for (final txn in inflowCandidates.take(20))
                              LedgerListTile(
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
      _message('收回金额需要大于 0');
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
      _message('已记录收回');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('记录收回失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _closeAdvance() async {
    final actions = widget.advanceActions;
    final advance = _advance;
    if (actions == null || advance == null || _busy) return;
    final outstanding = advance.outstandingCents;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('结束垫付？'),
        content: Text(
          outstanding >= advance.amountCents
              ? '原始支出会恢复为普通支出，按原月份计入。'
              : '剩下 ¥ ${Money(outstanding)} 不再等收回，会按原支出月份计为个人支出。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('继续等'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('结束垫付'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await actions.close(advance.id);
      _actions?.onChanged?.call();
      if (!mounted) return;
      _message('已结束垫付');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('结束垫付失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelAdvance() async {
    final actions = widget.advanceActions;
    final advance = _advance;
    if (actions == null || advance == null || _busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('取消补回要求？'),
        content: const Text('这笔资金流转恢复成普通转移，不再记待补回。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('取消补回'),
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
      _message('已取消补回要求');
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('取消补回失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editCounterparty() async {
    if (_actions == null) return;
    final accounts = widget.view.accounts.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final picked = await showLedgerModalBottomSheet<String>(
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
    final confirmed = await showLedgerDialog<bool>(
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

  /// 底部操作栏中间的周期记法：默认一次性，向上展开为周期 / 分期。
  Future<void> _openRecurringSheet() async {
    final actions = widget.recurringActions;
    if (actions == null || _busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final hasRule = _recurringVersion != null;
    final choice = await showLedgerModalBottomSheet<_RecurringChoice>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('记为周期性', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      hasRule
                          ? '这笔流水已经挂在周期规则上'
                          : '这笔流水默认是一次性，可以展开成周期或分期',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!hasRule) ...[
                ListTile(
                  key: const ValueKey('txn-recurring-period'),
                  leading: const Icon(Icons.event_repeat_outlined),
                  title: const Text('周期'),
                  subtitle: const Text('按频率重复，直到结束日或手动停止'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(_RecurringChoice.period),
                ),
                ListTile(
                  key: const ValueKey('txn-recurring-installment'),
                  leading: const Icon(Icons.view_timeline_outlined),
                  title: const Text('分期'),
                  subtitle: const Text('固定期数，到日期自动结束'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(_RecurringChoice.installment),
                ),
              ] else ...[
                ListTile(
                  key: const ValueKey('txn-recurring-edit'),
                  leading: const Icon(Icons.tune),
                  title: Text(
                    '修改周期（${recurringRuleLabel(_recurringVersion!)}）',
                  ),
                  subtitle: const Text('调整频率、期数或结束日'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(_RecurringChoice.edit),
                ),
                ListTile(
                  key: const ValueKey('txn-recurring-stop'),
                  leading: Icon(
                    Icons.event_busy_outlined,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    '停止周期',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  subtitle: const Text('之后的期次不再生成'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(_RecurringChoice.stop),
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case _RecurringChoice.period:
        await _applyRecurring(RecurringPlanMode.period);
      case _RecurringChoice.installment:
        await _applyRecurring(RecurringPlanMode.installment);
      case _RecurringChoice.edit:
        await _applyRecurring(
          _recurringVersion?.endDate == null
              ? RecurringPlanMode.period
              : RecurringPlanMode.installment,
          edit: true,
        );
      case _RecurringChoice.stop:
        await _stopRecurring();
    }
  }

  /// 收集周期参数并写入计划层；流水本身保持不变。
  Future<void> _applyRecurring(
    RecurringPlanMode mode, {
    bool edit = false,
  }) async {
    final actions = widget.recurringActions;
    if (actions == null || _busy) return;
    final current = _recurringVersion;
    final params = await showRecurringParamsDialog(
      context,
      mode: mode,
      anchor: _txn.occurredAt,
      now: DateTime.now(),
      initial: current == null
          ? null
          : RecurringParamsInput(
              recurrence: current.recurrence,
              firstDueAt: current.effectiveFrom,
              endDate: current.endDate,
            ),
    );
    if (params == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final input = _recurringFromTxn(params);
      if (edit && _recurringRuleId != null) {
        await actions.revise(_recurringRuleId!, input);
        if (!mounted) return;
        setState(() {
          _recurringVersion = RecurringRuleVersion(
            effectiveFrom: params.firstDueAt,
            kind: input.kind,
            title: input.title,
            amount: AmountPolicy.fixed(input.amountCents),
            recurrence: params.recurrence,
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            categoryId: input.categoryId,
            accountId: input.accountId,
            fromAccountId: input.fromAccountId,
            toAccountId: input.toAccountId,
            endDate: params.endDate,
            sourceTxnId: input.sourceTxnId,
          );
        });
        _message('已更新周期：${recurringRuleLabel(_recurringVersion!)}');
      } else {
        final ruleId = await actions.createFromTxn(input);
        if (!mounted) return;
        setState(() {
          _recurringRuleId = ruleId;
          _recurringVersion = RecurringRuleVersion(
            effectiveFrom: params.firstDueAt,
            kind: input.kind,
            title: input.title,
            amount: AmountPolicy.fixed(input.amountCents),
            recurrence: params.recurrence,
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            categoryId: input.categoryId,
            accountId: input.accountId,
            fromAccountId: input.fromAccountId,
            toAccountId: input.toAccountId,
            endDate: params.endDate,
            sourceTxnId: input.sourceTxnId,
          );
        });
        _message('已创建周期计划：${recurringRuleLabel(_recurringVersion!)}');
      }
      _actions?.onChanged?.call();
    } catch (error) {
      if (mounted) _message('${edit ? '更新' : '创建'}周期失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopRecurring() async {
    final actions = widget.recurringActions;
    final ruleId = _recurringRuleId;
    if (actions == null || ruleId == null || _busy) return;
    setState(() => _busy = true);
    try {
      await actions.stop(ruleId, effectiveFrom: DateTime.now());
      if (!mounted) return;
      setState(() {
        _recurringRuleId = null;
        _recurringVersion = null;
      });
      _message('已停止周期，这笔流水回到一次性');
      _actions?.onChanged?.call();
    } catch (error) {
      if (mounted) _message('停止周期失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  RecurringFromTxn _recurringFromTxn(RecurringParamsInput params) {
    final kind = planKindOfTxnFlow(_txn.flow)!;
    final title = _txn.displayTitle.trim();
    return RecurringFromTxn(
      kind: kind,
      title: title.isNotEmpty
          ? title
          : switch (kind) {
              PlanKind.income => '周期收入',
              PlanKind.transfer => '周期转移',
              _ => '周期支出',
            },
      amountCents: _txn.amountCents,
      sourceTxnId: _txn.id,
      firstDueAt: params.firstDueAt,
      recurrence: params.recurrence,
      endDate: params.endDate,
      categoryId: kind == PlanKind.transfer ? null : _txn.categoryId,
      accountId: kind == PlanKind.transfer ? null : _txn.accountId,
      fromAccountId: kind == PlanKind.transfer
          ? widget.transferGroup?.fromAccountId
          : null,
      toAccountId: kind == PlanKind.transfer
          ? widget.transferGroup?.toAccountId
          : null,
    );
  }

  Widget _advanceSection(BuildContext context, ThemeData theme) {
    final advance = _advance!;
    final colors = theme.colorScheme;
    final payable = advance.isPayable;
    final external = advance.isExternalReceivable;
    final origin = widget.view.txns
        .where(
          (txn) =>
              txn.advanceId == advance.id &&
              txn.advanceRole == AdvanceRole.origin,
        )
        .firstOrNull;
    final canAct = widget.advanceActions != null && !_busy;
    final canSettle = canAct && external && !advance.isSettled;
    final canClose = canAct && external && !advance.isSettled;
    final canCancel =
        canAct &&
        !payable &&
        !external &&
        advance.repaidCents == 0 &&
        advance.writtenOffCents == 0;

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
            '${payable ? '借入' : '垫付'} ¥ ${Money(advance.amountCents)}',
            if (advance.repaidCents > 0)
              '${payable ? '已还' : '已收回'} ¥ ${Money(advance.repaidCents)}',
            if (advance.personalCents > 0)
              '个人承担 ¥ ${Money(advance.personalCents)}',
            if (advance.externalParty?.trim().isNotEmpty ?? false)
              '对象 ${advance.externalParty!.trim()}',
            if (advance.dueAt != null) '约定 ${_dateTimeText(advance.dueAt!)}',
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
        if (canSettle || canClose || canCancel) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (canSettle)
                FilledButton.tonal(
                  key: const ValueKey('advance-settle'),
                  onPressed: _settleAdvance,
                  child: const Text('记收回'),
                ),
              if (canClose)
                OutlinedButton(
                  key: const ValueKey('advance-close'),
                  onPressed: _closeAdvance,
                  child: const Text('结束垫付'),
                ),
              if (canCancel)
                TextButton(
                  key: const ValueKey('advance-cancel'),
                  onPressed: _cancelAdvance,
                  child: const Text('取消补回'),
                ),
            ],
          ),
        ] else if (payable) ...[
          const SizedBox(height: 4),
          Text('借入的还款在「往来 → 待还」里记录。', style: theme.textTheme.bodySmall),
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
    final classificationColor = switch (_txn.flow) {
      FlowKind.income || FlowKind.yieldIncome => colors.primary,
      FlowKind.expense => colors.error,
      FlowKind.transfer => colors.secondary,
      _ => colors.onSurfaceVariant,
    };
    final classificationBackground = switch (_txn.flow) {
      FlowKind.income || FlowKind.yieldIncome => colors.primaryContainer,
      FlowKind.expense => colors.errorContainer,
      FlowKind.transfer => colors.secondaryContainer,
      _ => colors.surfaceContainerHigh,
    };
    final classificationOnColor =
        ThemeData.estimateBrightnessForColor(classificationColor) ==
            Brightness.dark
        ? colors.onPrimary
        : colors.onSurface;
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

    return Scaffold(
      body: SafeArea(
        child: SizedBox.expand(
          child: Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          key: const ValueKey('txn-close'),
                          tooltip: '关闭',
                          onPressed: () => Navigator.of(context).pop(),
                          iconSize: 22,
                          style: IconButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.all(8),
                          ),
                          icon: const Icon(Icons.close),
                        ),
                        const Spacer(),
                        if (_txn.status != TxnStatus.ok)
                          _StatusPill(
                            label: _statusLabel(_txn.status),
                            color: _txn.status == TxnStatus.pending
                                ? colors.tertiary
                                : colors.error,
                          ),
                      ],
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      Center(
                        child: Column(
                          children: [
                            Semantics(
                              button: true,
                              label: '修改分类',
                              child: InkWell(
                                key: const ValueKey(
                                  'txn-classification-button',
                                ),
                                onTap: _actions == null || _busy
                                    ? null
                                    : _openClassification,
                                borderRadius: context.ledgerShapes.circular(20),
                                child: Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    color: classificationBackground,
                                    borderRadius: context.ledgerShapes.circular(
                                      20,
                                    ),
                                  ),
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Center(
                                        child: Icon(
                                          txnIconOf(_txn),
                                          size: 27,
                                          color: classificationColor,
                                        ),
                                      ),
                                      if (_actions != null)
                                        Positioned(
                                          right: 5,
                                          bottom: 5,
                                          child: Container(
                                            width: 22,
                                            height: 22,
                                            decoration: BoxDecoration(
                                              color: classificationColor,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: colors.surface,
                                                width: 2,
                                              ),
                                            ),
                                            child: Icon(
                                              Icons.edit_outlined,
                                              size: 11,
                                              color: classificationOnColor,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              [
                                _txnFlowLabel(_txn),
                                if (_txn.flow == FlowKind.expense ||
                                    _txn.flow == FlowKind.income)
                                  _categoryLabel(),
                              ].join(' · '),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontSize: context.ledgerType(10.5),
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (perspectives.isNotEmpty)
                              _TransferTitleTabs(
                                perspectives: perspectives,
                                currentAccountId: _txn.accountId,
                                enabled: !_busy,
                                onSelect: _selectPerspective,
                              )
                            else
                              InkWell(
                                key: const ValueKey('txn-edit-title'),
                                onTap: _actions == null || _busy
                                    ? null
                                    : _editTitle,
                                borderRadius: context.ledgerShapes.smallRadius,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    _titleOf(_txn),
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      fontSize: context.ledgerType(14),
                                    ),
                                  ),
                                ),
                              ),
                            const SizedBox(height: 4),
                            InkWell(
                              key: const ValueKey('txn-edit-amount'),
                              onTap: _actions == null || _busy
                                  ? null
                                  : _editAmount,
                              borderRadius: context.ledgerShapes.smallRadius,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                child: Text(
                                  txnAmountText(_txn),
                                  style: ledgerMoneyStyle(
                                    context,
                                    size: 28,
                                    color: txnAmountColor(_txn, colors),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _dateTimeText(_txn.occurredAt),
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: context.ledgerType(10.5),
                              ),
                            ),
                            if (platforms.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                alignment: WrapAlignment.center,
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
                            ],
                          ],
                        ),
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
                      const SizedBox(height: 20),
                      IgnorePointer(
                        ignoring: _busy,
                        child: Column(
                          children: [
                            LedgerAccountPicker(
                              controlKey: const ValueKey(
                                'txn-account-dropdown',
                              ),
                              leadingKey: const ValueKey('txn-account-leading'),
                              enabled: _actions != null && !_busy,
                              value: _txn.accountId,
                              options: [
                                for (final item
                                    in widget.view.accounts.toList()..sort(
                                      (a, b) => a.displayName.compareTo(
                                        b.displayName,
                                      ),
                                    ))
                                  LedgerAccountOption.account(item),
                              ],
                              unselectedLabel: accountName.isEmpty
                                  ? '选择账户'
                                  : accountName,
                              unselectedSubtitle: account == null
                                  ? '账户信息缺失'
                                  : [
                                      accountTypeLabel(account.type),
                                      account.claimed ? '已登记' : '未登记',
                                    ].join(' · '),
                              onChanged: _setAccount,
                            ),
                            const SizedBox(height: 12),
                            Container(
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerLowest,
                                borderRadius: context.ledgerShapes.cardRadius,
                                border: Border.all(
                                  color: colors.outlineVariant,
                                ),
                              ),
                              child: Column(
                                children: [
                                  _EditableDetailRow(
                                    label: '对方',
                                    value: _txn.counterparty.trim().isEmpty
                                        ? '添加对方'
                                        : _txn.counterparty,
                                    onTap: _actions == null
                                        ? null
                                        : _editCounterparty,
                                    editKey: const ValueKey(
                                      'txn-edit-counterparty',
                                    ),
                                    labelKey: const ValueKey(
                                      'txn-edit-counterparty-label',
                                    ),
                                  ),
                                  Divider(
                                    height: 1,
                                    color: colors.outlineVariant,
                                  ),
                                  _EditableDetailRow(
                                    label: '说明',
                                    value: _txn.description.trim().isEmpty
                                        ? '添加说明'
                                        : _txn.description,
                                    onTap: _actions == null
                                        ? null
                                        : _editDescription,
                                    editKey: const ValueKey(
                                      'txn-edit-description',
                                    ),
                                    labelKey: const ValueKey(
                                      'txn-edit-description-label',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: _detailSectionGap),
                      Text(
                        '更多信息',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontSize: context.ledgerType(12),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (sourceLabel.isNotEmpty)
                        _DetailRow(label: '来源', value: sourceLabel),
                      if (platforms.isNotEmpty)
                        _DetailRow(
                          label: '平台',
                          value: platforms.map(txnPlatformLabel).join(' · '),
                        ),
                      _DetailRow(
                        label: '账户状态',
                        value: account?.claimed == true ? '已登记' : '未登记',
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
                        _DetailRow(
                          label: '账单行号',
                          value: '第 ${_txn.rowIndex} 行',
                        ),
                      if (_advance != null) _advanceSection(context, theme),
                      if (linkedTxn != null)
                        LedgerListTile(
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
                        const Divider(height: _detailSectionGap),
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
                    ],
                  ),
                ),
              ),
              if (_actions != null &&
                  _txn.advanceRole != AdvanceRole.settlement)
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: colors.outlineVariant),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Row(
                    children: [
                      if (_advance == null &&
                          widget.advanceActions != null &&
                          (_txn.flow == FlowKind.expense ||
                              _txn.flow == FlowKind.income)) ...[
                        Expanded(
                          child: FilledButton.tonalIcon(
                            key: ValueKey(
                              _txn.flow == FlowKind.income
                                  ? 'txn-mark-payable'
                                  : 'txn-mark-receivable',
                            ),
                            onPressed: _busy
                                ? null
                                : () => _markAdvance(
                                    payable: _txn.flow == FlowKind.income,
                                  ),
                            icon: Icon(
                              _txn.flow == FlowKind.income
                                  ? Icons.assignment_return_outlined
                                  : Icons.call_received_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _txn.flow == FlowKind.income ? '待还' : '待收',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontSize: context.ledgerType(12),
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(46),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: context.ledgerShapes.circular(14),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      if (_canRecur) ...[
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('txn-recurring'),
                            onPressed: _busy ? null : _openRecurringSheet,
                            icon: const Icon(
                              Icons.event_repeat_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _recurringVersion == null
                                  ? '一次性'
                                  : recurringRuleLabel(_recurringVersion!),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontSize: context.ledgerType(12),
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(46),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: context.ledgerShapes.circular(14),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('txn-delete'),
                          onPressed: _busy ? null : _delete,
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: Text(
                            '删除',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontSize: context.ledgerType(12),
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colors.error,
                            minimumSize: const Size.fromHeight(46),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(
                              color: colors.error.withValues(alpha: 0.48),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: context.ledgerShapes.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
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
                fontSize: context.ledgerType(10),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: context.ledgerType(12),
              ),
            ),
          ),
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
    required this.labelKey,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Key editKey;
  final Key labelKey;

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
          labelKey: labelKey,
          trailing: onTap == null
              ? null
              : Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant
                      .withValues(alpha: 0.7),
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
    required this.labelKey,
    required this.trailing,
  });

  final String label;
  final String value;
  final bool enabled;
  final Key labelKey;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _detailCardInset,
        vertical: 13,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: _detailCardLabelWidth,
            child: Text(
              label,
              key: labelKey,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: context.ledgerType(12),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: enabled ? colors.onSurface : colors.onSurfaceVariant,
                fontSize: context.ledgerType(16),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

typedef _ClassificationChoice = ({
  FlowKind flow,
  String? categoryId,
  bool clearCategory,
  _ClassificationAction action,
});

enum _ClassificationAction { applyFlow, receivable, payable, transfer }

class _ClassificationSheet extends StatefulWidget {
  const _ClassificationSheet({
    required this.tree,
    required this.initialFlow,
    required this.initialCategoryId,
  });

  final CategoryTree tree;
  final FlowKind initialFlow;
  final String? initialCategoryId;

  @override
  State<_ClassificationSheet> createState() => _ClassificationSheetState();
}

class _ClassificationSheetState extends State<_ClassificationSheet> {
  late LedgerEntryGroup _group = _groupOf(widget.initialFlow);
  late LedgerEntryVariant _variant = widget.initialFlow == FlowKind.transfer
      ? LedgerEntryVariant.transfer
      : LedgerEntryVariant.standard;
  late String? _categoryId = _initialCategory();

  LedgerEntryGroup _groupOf(FlowKind flow) => switch (flow) {
    FlowKind.income => LedgerEntryGroup.income,
    FlowKind.excluded || FlowKind.transfer => LedgerEntryGroup.excluded,
    _ => LedgerEntryGroup.expense,
  };

  FlowKind get _flow => switch ((_group, _variant)) {
    (_, LedgerEntryVariant.transfer) => FlowKind.transfer,
    (LedgerEntryGroup.excluded, _) => FlowKind.excluded,
    (LedgerEntryGroup.income, _) => FlowKind.income,
    _ => FlowKind.expense,
  };

  String? _initialCategory() {
    if (_flow != FlowKind.expense && _flow != FlowKind.income) return null;
    final node = widget.tree.byId(widget.initialCategoryId);
    if (node == null || widget.tree.isArchived(node.id)) return null;
    final kind = _flow == FlowKind.income
        ? CategoryKind.income
        : CategoryKind.expense;
    return node.kind == kind ? node.id : null;
  }

  CategoryKind? get _categoryKind => switch (_flow) {
    _ when _variant != LedgerEntryVariant.standard => null,
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income => CategoryKind.income,
    _ => null,
  };

  void _setGroup(LedgerEntryGroup group) {
    if (group == _group) return;
    setState(() {
      _group = group;
      _variant = LedgerEntryVariant.standard;
      _categoryId = null;
    });
  }

  void _setVariant(LedgerEntryVariant variant) {
    setState(() {
      _variant = _variant == variant ? LedgerEntryVariant.standard : variant;
      _categoryId = null;
    });
  }

  void _confirm() {
    final action = switch (_variant) {
      LedgerEntryVariant.receivable => _ClassificationAction.receivable,
      LedgerEntryVariant.payable => _ClassificationAction.payable,
      LedgerEntryVariant.transfer => _ClassificationAction.transfer,
      _ => _ClassificationAction.applyFlow,
    };
    Navigator.of(context).pop((
      flow: _flow,
      categoryId: _categoryKind == null ? null : _categoryId,
      clearCategory: _categoryId == null,
      action: action,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final kind = _categoryKind;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('修改分类', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text('先选交易类型，再选下级分类', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: LedgerEntryModeSelector(
                group: _group,
                variant: _variant,
                onGroupChanged: _setGroup,
                onVariantChanged: _setVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (kind == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Text(
                  _variant == LedgerEntryVariant.transfer
                      ? '资金转移不用分类；确定后继续选择转出与转入账户。'
                      : _variant == LedgerEntryVariant.receivable
                      ? '确定后选择待收对象，这笔支出会转为垫付。'
                      : _variant == LedgerEntryVariant.payable
                      ? '确定后选择还款对象，这笔收入会转为待还。'
                      : '不计入会保留流水，但不参与收支统计。',
                  style: theme.textTheme.bodySmall,
                ),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: CategoryGrid(
                    tree: widget.tree,
                    kind: kind,
                    selectedId: _categoryId,
                    onSelected: (id) => setState(() => _categoryId = id),
                  ),
                ),
              ),
            Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.outlineVariant)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(onPressed: _confirm, child: const Text('确定')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SingleFieldEditSheet extends StatefulWidget {
  const _SingleFieldEditSheet({
    required this.title,
    required this.label,
    required this.initial,
    required this.hint,
    this.prefixText,
    this.keyboardType,
    this.minLines = 1,
    this.maxLines = 1,
  });

  final String title;
  final String label;
  final String initial;
  final String hint;
  final String? prefixText;
  final TextInputType? keyboardType;
  final int minLines;
  final int maxLines;

  @override
  State<_SingleFieldEditSheet> createState() => _SingleFieldEditSheetState();
}

class _SingleFieldEditSheetState extends State<_SingleFieldEditSheet> {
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
              Text(widget.title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                autofocus: true,
                keyboardType: widget.keyboardType,
                minLines: widget.minLines,
                maxLines: widget.maxLines,
                decoration: InputDecoration(
                  labelText: widget.label,
                  hintText: widget.hint,
                  prefixText: widget.prefixText,
                ),
              ),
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
                        Navigator.of(context).pop(_controller.text.trim()),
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
                color: active
                    ? colors.primary
                    : colors.primary.withValues(alpha: 0),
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

FlowKind _editableFlowOf(FlowKind flow) => switch (flow) {
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  FlowKind.transfer => FlowKind.transfer,
  _ => FlowKind.expense,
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
