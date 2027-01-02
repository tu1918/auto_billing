import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/category_usage.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../theme/page_themes.dart';
import 'category_grid.dart';
import 'entry_mode_selector.dart';
import 'ledger_controls.dart';
import './ledger_dropdown.dart';
import './ledger_list_tile.dart';
import 'advance_budget_picker.dart';
import 'party_picker.dart';
import 'recurring_params_dialog.dart';
import 'txn_visuals.dart';
import './ledger_form_dialog.dart';
import './ledger_help_tip.dart';

/// 流水编辑的共享入口：分类（记法 + 类目）、金额、垫付、周期事件与删除。
/// 详情弹层与流水行的点按 / 长按操作都走这里，避免两处各写一套流程。

// ---------------------------------------------------------------------------
// 写操作契约：由页面把用例绑到这里。
// ---------------------------------------------------------------------------

/// 详情弹层与流水行共用的写操作。调用方已经绑定好当前流水。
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

/// 垫付动作。调用方把 usecase 绑到这里，编辑入口只负责收集参数。
final class AdvanceActions {
  const AdvanceActions({
    required this.markReimbursable,
    required this.markPayable,
    required this.settle,
    required this.close,
    required this.cancel,
    this.createParty,
    this.assignToRepaymentPlan,
    this.repaymentPlans = const [],
    this.budgetOptions = const [],
  });

  final Future<void> Function({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
    bool settleToOrigin,
    String? budgetId,
  })
  markReimbursable;
  final Future<void> Function({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
    bool settleToOrigin,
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

  /// 把消费支出归入一个内置或自定义的智能还款计划。
  final Future<void> Function({
    required String txnId,
    required String profileId,
  })?
  assignToRepaymentPlan;

  final List<SmartRepaymentPlanProfile> repaymentPlans;

  /// 垫付时可选的要占用的分配预算。
  final List<AdvanceBudgetOption> budgetOptions;
}

// ---------------------------------------------------------------------------
// 分类：先选记法（支出 / 收入 / 不计入及其变体），再选下级分类。
// ---------------------------------------------------------------------------

typedef TxnClassificationChoice = ({
  FlowKind flow,
  String? categoryId,
  bool clearCategory,
  TxnClassificationAction action,
});

enum TxnClassificationAction { applyFlow, receivable, payable, transfer }

/// 分类弹层；详情弹层的大 icon 与流水行的主 icon 都打开它。
Future<TxnClassificationChoice?> showTxnClassificationChoice(
  BuildContext context, {
  required LedgerView view,
  required FlowKind initialFlow,
  required String? initialCategoryId,
  bool showVariants = true,
  bool allowTransfer = true,
}) {
  return showLedgerModalBottomSheet<TxnClassificationChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => TxnClassificationSheet(
      view: view,
      initialFlow: initialFlow,
      initialCategoryId: initialCategoryId,
      showVariants: showVariants,
      allowTransfer: allowTransfer,
    ),
  );
}

FlowKind? manualFlowOf(FlowKind flow) => switch (flow) {
  FlowKind.expense => FlowKind.expense,
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  _ => null,
};

FlowKind editableFlowOf(FlowKind flow) => switch (flow) {
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  FlowKind.transfer => FlowKind.transfer,
  _ => FlowKind.expense,
};

/// 分类入口的统一编排：展示弹层后按选择落库。
/// [markTransfer] / [markAdvance] 返回是否完成；详情弹层借此在
/// 标记成功后关闭自己，流水行则只刷新列表。
Future<void> classifyTxnEntry(
  BuildContext context, {
  required Txn txn,
  required LedgerView view,
  required Future<void> Function(FlowKind flow) setFlow,
  required Future<void> Function(String? categoryId) setCategory,
  required Future<bool> Function() markTransfer,
  required Future<bool> Function(bool payable) markAdvance,
  bool allowTransfer = true,
}) async {
  final choice = await showTxnClassificationChoice(
    context,
    view: view,
    initialFlow: editableFlowOf(txn.flow),
    initialCategoryId: txn.categoryId,
    allowTransfer: allowTransfer,
  );
  if (choice == null || !context.mounted) return;
  if (choice.action == TxnClassificationAction.transfer) {
    if (txn.flow != FlowKind.transfer) await markTransfer();
    return;
  }
  if (choice.action == TxnClassificationAction.receivable ||
      choice.action == TxnClassificationAction.payable) {
    if (txn.flow != choice.flow) await setFlow(choice.flow);
    await markAdvance(choice.action == TxnClassificationAction.payable);
    return;
  }
  if (manualFlowOf(txn.flow) != choice.flow) {
    await setFlow(choice.flow);
    if (!context.mounted) return;
  }
  if (choice.categoryId != txn.categoryId) {
    await setCategory(choice.categoryId);
  }
}

class TxnClassificationSheet extends StatefulWidget {
  const TxnClassificationSheet({
    super.key,
    required this.view,
    required this.initialFlow,
    required this.initialCategoryId,
    this.showVariants = true,
    this.allowTransfer = true,
  });

  final LedgerView view;
  final FlowKind initialFlow;
  final String? initialCategoryId;
  final bool showVariants;

  final bool allowTransfer;

  @override
  State<TxnClassificationSheet> createState() => _TxnClassificationSheetState();
}

class _TxnClassificationSheetState extends State<TxnClassificationSheet> {
  late LedgerEntryGroup _group = _groupOf(widget.initialFlow);
  late LedgerEntryVariant _variant =
      widget.allowTransfer && widget.initialFlow == FlowKind.transfer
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
    final tree = widget.view.categories;
    final node = tree.byId(widget.initialCategoryId);
    if (node == null || tree.isArchived(node.id)) return null;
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
      LedgerEntryVariant.receivable => TxnClassificationAction.receivable,
      LedgerEntryVariant.payable => TxnClassificationAction.payable,
      LedgerEntryVariant.transfer => TxnClassificationAction.transfer,
      _ => TxnClassificationAction.applyFlow,
    };
    Navigator.of(context).pop((
      flow: _flow,
      categoryId: _categoryKind == null ? null : _categoryId,
      clearCategory: _categoryId == null,
      action: action,
    ));
  }

  /// 点类目后的处理：没有下级的类目（叶子类目）直接确认并关闭弹层；
  /// 带下级的大类先展开二级，由用户在二级里挑。
  void _handleCategorySelected(String? id) {
    if (id != null && widget.view.categories.childrenOf(id).isNotEmpty) {
      setState(() => _categoryId = id);
      return;
    }
    _categoryId = id;
    _confirm();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final kind = _categoryKind;
    final tree = widget.view.categories;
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
                showVariants: widget.showVariants,
                showTransfer: widget.allowTransfer,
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
                    tree: tree,
                    kind: kind,
                    selectedId: _categoryId,
                    onSelected: _handleCategorySelected,
                    frequentCategoryIds: frequentCategoryIdsOf(
                      widget.view,
                      kind: kind,
                    ),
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

// ---------------------------------------------------------------------------
// 单字段编辑与金额。
// ---------------------------------------------------------------------------

/// 修改标题 / 金额 / 说明共用的单字段弹层。
class TxnSingleFieldSheet extends StatefulWidget {
  const TxnSingleFieldSheet({
    super.key,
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
  State<TxnSingleFieldSheet> createState() => _TxnSingleFieldSheetState();
}

class _TxnSingleFieldSheetState extends State<TxnSingleFieldSheet> {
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

Future<String?> showTxnTextFieldSheet(
  BuildContext context, {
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
    builder: (_) => TxnSingleFieldSheet(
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

/// 直接改金额：弹出单字段弹层，校验后写回。
/// 返回保存后的金额（分）；取消或失败返回 null。
Future<int?> editTxnAmountViaSheet(
  BuildContext context, {
  required Txn txn,
  required Future<void> Function({int? amountCents}) setDetails,
  required void Function()? onChanged,
}) async {
  final value = await showTxnTextFieldSheet(
    context,
    title: '修改金额',
    label: '金额（元）',
    initial: Money(txn.amountCents).toString(),
    hint: '例如 12.50',
    prefixText: '¥ ',
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
  );
  if (value == null || !context.mounted) return null;
  final amount = Money.tryParse(value);
  if (amount == null || amount.cents <= 0) {
    _snack(context, '金额需要大于 0');
    return null;
  }
  if (amount.cents == txn.amountCents) return null;
  try {
    await setDetails(amountCents: amount.cents);
    onChanged?.call();
    if (!context.mounted) return amount.cents;
    _snack(context, '已保存修改');
    return amount.cents;
  } catch (error) {
    if (context.mounted) _snack(context, '保存修改失败：$error');
    return null;
  }
}

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

// ---------------------------------------------------------------------------
// 垫付：待收 / 待还标记。
// ---------------------------------------------------------------------------

String _advanceDateText(DateTime at) =>
    '${at.year.toString().padLeft(4, '0')}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';

Future<void> _pickAdvanceDate(
  BuildContext context, {
  required bool payable,
  required DateTime? current,
  required void Function(DateTime value) onChanged,
}) async {
  final picked = await showDatePicker(
    context: context,
    initialDate: current ?? DateTime.now(),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
    helpText: payable ? '选择约定还款日期' : '选择约定归还日期',
  );
  if (picked != null) {
    onChanged(DateTime(picked.year, picked.month, picked.day, 12));
  }
}

/// 智能还款计划选择结果：`profileId` 为空表示明确选了「不记入还款计划」。
typedef SmartRepaymentPlanChoice = ({String? profileId});

/// 从底部弹层里挑一个智能还款计划。
///
/// 记一笔与流水详情共用这一个弹层：记一笔直接带回选择，
/// 已经落账的流水则交给 [markTxnAdvance] 写入归属。
/// 返回 null 表示用户没有选择、直接关掉了弹层。
Future<SmartRepaymentPlanChoice?> showSmartRepaymentPlanPicker(
  BuildContext context, {
  required List<SmartRepaymentPlanProfile> profiles,
  String? selectedId,
  bool allowClear = false,
}) {
  return showLedgerModalBottomSheet<SmartRepaymentPlanChoice>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: ListView(
        key: const ValueKey('txn-smart-repayment-picker'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
            child: Text(
              '加入哪个智能还款计划？',
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
          ),
          if (allowClear)
            ListTile(
              key: const ValueKey('txn-smart-repayment-clear'),
              leading: const Icon(Icons.link_off_rounded),
              title: const Text('不记入还款计划'),
              subtitle: const Text('这笔支出只计入收支'),
              selected: selectedId == null,
              trailing: selectedId == null
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.of(sheetContext).pop((profileId: null)),
            ),
          for (final profile in profiles)
            ListTile(
              key: ValueKey('txn-smart-repayment-${profile.id}'),
              leading: const Icon(Icons.event_repeat_outlined),
              title: Text(profile.title),
              subtitle: Text(
                profile.statementDay == null && profile.dueDay == null
                    ? '尚未设置账期'
                    : '${profile.statementDay == null ? '出账日未设置' : '${profile.statementDay} 日出账'}'
                          ' · '
                          '${profile.dueDay == null ? '还款日未设置' : '${profile.dueDay} 日还款'}',
              ),
              selected: profile.id == selectedId,
              trailing: profile.id == selectedId
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () =>
                  Navigator.of(sheetContext).pop((profileId: profile.id)),
            ),
        ],
      ),
    ),
  );
}

/// 标记待收（支出）或待还（收入）：选对象、填备注后落库。
/// 成功返回 true；详情弹层借此关闭自己，流水行只刷新。
Future<bool> markTxnAdvance(
  BuildContext context, {
  required Txn txn,
  required LedgerView view,
  required bool payable,
  required AdvanceActions advanceActions,
  required void Function()? onChanged,
  bool accountTrackingEnabled = true,
}) async {
  if (payable && txn.direction == Direction.outflow) {
    final assign = advanceActions.assignToRepaymentPlan;
    final profiles = advanceActions.repaymentPlans
        .where((profile) => !profile.archived)
        .toList();
    final picked = await showSmartRepaymentPlanPicker(
      context,
      profiles: profiles,
    );
    final selected = picked?.profileId;
    if (selected == null || !context.mounted) return false;
    if (assign == null) {
      _snack(context, '智能还款计划暂不可用');
      return false;
    }
    try {
      await assign(txnId: txn.id, profileId: selected);
      onChanged?.call();
      if (!context.mounted) return true;
      final title = profiles
          .where((profile) => profile.id == selected)
          .firstOrNull
          ?.title;
      _snack(context, '已加入${title ?? ''}还款计划');
      return true;
    } catch (error) {
      if (context.mounted) _snack(context, '加入还款计划失败：$error');
      return false;
    }
  }

  final selection = await showPartyPicker(context, view: view);
  if (selection == null || !context.mounted) return false;
  final reason = TextEditingController();
  DateTime? dueAt;
  String? budgetId;

  /// 日常收回的钱大多进了别的账户：标记入口同样默认不强制补回。
  var settleToOrigin = false;
  final confirmed = await showLedgerDialog<bool>(
    context: context,
    builder: (dialogContext) => LedgerFormDialog(
      title: Text(payable ? '标记为待还' : '标记为可报销垫付'),
      confirmLabel: '标记',
      onConfirm: () => Navigator.of(dialogContext).pop(true),
      child: StatefulBuilder(
        builder: (dialogContext, setDialogState) => Column(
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
            LedgerListTile(
              key: const ValueKey('txn-advance-due-date'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: Text(payable ? '约定还款日期' : '约定归还日期'),
              subtitle: Text(dueAt == null ? '未设置' : _advanceDateText(dueAt!)),
              trailing: dueAt == null
                  ? const Icon(Icons.chevron_right)
                  : IconButton(
                      tooltip: '取消日期',
                      onPressed: () => setDialogState(() => dueAt = null),
                      icon: const Icon(Icons.close, size: 18),
                    ),
              onTap: () => _pickAdvanceDate(
                dialogContext,
                payable: payable,
                current: dueAt,
                onChanged: (value) => setDialogState(() => dueAt = value),
              ),
            ),
            if (!payable)
              LedgerListTile(
                key: const ValueKey('txn-advance-budget'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.pie_chart_outline, size: 20),
                title: const Text('占用预算'),
                subtitle: Text(
                  budgetId == null
                      ? '不占用预算'
                      : (advanceActions.budgetOptions
                                .where((option) => option.id == budgetId)
                                .firstOrNull
                                ?.title ??
                            '已选预算'),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () async {
                  final picked = await showAdvanceBudgetPicker(
                    context,
                    options: advanceActions.budgetOptions,
                    selectedId: budgetId,
                  );
                  if (picked == null) return;
                  setDialogState(() => budgetId = picked.isEmpty ? null : picked);
                },
              ),
            if (accountTrackingEnabled && txn.accountId != null)
              LedgerSwitchListTile(
                key: const ValueKey('txn-advance-settle-origin'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('补回原账户'),
                value: settleToOrigin,
                onChanged: (value) =>
                    setDialogState(() => settleToOrigin = value),
              ),
          ],
        ),
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    if (selection.isNew) {
      await advanceActions.createParty?.call(selection.name);
    }
    if (payable) {
      await advanceActions.markPayable(
        txnId: txn.id,
        externalParty: selection.name,
        dueAt: dueAt,
        reason: reason.text.trim(),
        settleToOrigin: settleToOrigin,
      );
    } else {
      await advanceActions.markReimbursable(
        txnId: txn.id,
        externalParty: selection.name,
        dueAt: dueAt,
        reason: reason.text.trim(),
        settleToOrigin: settleToOrigin,
        budgetId: budgetId,
      );
    }
    onChanged?.call();
    if (!context.mounted) return true;
    _snack(context, payable ? '已标记为待还' : '已标记为可报销垫付');
    return true;
  } catch (error) {
    if (context.mounted)
      _snack(context, '${payable ? '标记待还' : '标记垫付'}失败：$error');
    return false;
  }
}

// ---------------------------------------------------------------------------
// 周期事件：账单本身没有周期性；这里以流水为模板创建 / 修改计划层的周期规则。
// ---------------------------------------------------------------------------

/// 周期事件弹层里的选项。
enum _RecurringChoice { period, installment, edit, stop }

/// 一次周期事件编辑后的状态：ruleId / version 为 null 表示已停止。
final class TxnRecurringEditResult {
  const TxnRecurringEditResult({this.ruleId, this.version});

  final String? ruleId;
  final RecurringRuleVersion? version;
}

/// 以这笔流水为模板创建 / 修改 / 停止周期事件；流水本身保持不变。
/// 返回编辑后的规则状态，供调用方同步本地展示；取消返回 null。
///
/// [preferredMode] 用于流水右上角已经明确选择了「分期」或「周期」的入口：
/// 新计划直接打开对应参数窗；已有计划时仍进入修改 / 停止面板，避免重复创建。
/// [allowInstallment] 用于没有单独拆出「分期」入口的旧调用点。
Future<TxnRecurringEditResult?> editTxnRecurring(
  BuildContext context, {
  required Txn txn,
  required TransferGroup? transferGroup,
  required RecurringActions recurringActions,
  required String? existingRuleId,
  required RecurringRuleVersion? existingVersion,
  required void Function()? onChanged,
  bool allowInstallment = true,
  RecurringPlanMode? preferredMode,
}) async {
  final hasRule = existingVersion != null;
  if (!hasRule && preferredMode != null) {
    return _applyRecurring(
      context,
      txn: txn,
      transferGroup: transferGroup,
      recurringActions: recurringActions,
      existingRuleId: existingRuleId,
      existingVersion: existingVersion,
      onChanged: onChanged,
      mode: preferredMode,
    );
  }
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
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('周期事件', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        if (hasRule)
                          Text(
                            '这笔流水已经挂在周期事件上',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (!hasRule)
                    const LedgerHelpTip(
                      message:
                          '账单本身是一次性的；以它为模板创建周期事件，'
                          '之后的期次自动生成',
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
              if (allowInstallment)
                ListTile(
                  key: const ValueKey('txn-recurring-installment'),
                  leading: const Icon(Icons.view_timeline_outlined),
                  title: const Text('分期'),
                  subtitle: const Text('固定期数，到日期自动结束'),
                  onTap: () =>
                      Navigator.of(sheetContext)
                          .pop(_RecurringChoice.installment),
                ),
            ] else ...[
              ListTile(
                key: const ValueKey('txn-recurring-edit'),
                leading: const Icon(Icons.tune),
                title: Text('修改周期（${recurringRuleLabel(existingVersion)}）'),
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
  if (choice == null || !context.mounted) return null;
  switch (choice) {
    case _RecurringChoice.period:
      return _applyRecurring(
        context,
        txn: txn,
        transferGroup: transferGroup,
        recurringActions: recurringActions,
        existingRuleId: existingRuleId,
        existingVersion: existingVersion,
        onChanged: onChanged,
        mode: RecurringPlanMode.period,
      );
    case _RecurringChoice.installment:
      return _applyRecurring(
        context,
        txn: txn,
        transferGroup: transferGroup,
        recurringActions: recurringActions,
        existingRuleId: existingRuleId,
        existingVersion: existingVersion,
        onChanged: onChanged,
        mode: RecurringPlanMode.installment,
      );
    case _RecurringChoice.edit:
      return _applyRecurring(
        context,
        txn: txn,
        transferGroup: transferGroup,
        recurringActions: recurringActions,
        existingRuleId: existingRuleId,
        existingVersion: existingVersion,
        onChanged: onChanged,
        mode: existingVersion?.endDate == null
            ? RecurringPlanMode.period
            : RecurringPlanMode.installment,
        edit: true,
      );
    case _RecurringChoice.stop:
      return _stopRecurring(
        context,
        ruleId: existingRuleId,
        recurringActions: recurringActions,
        onChanged: onChanged,
      );
  }
}

Future<TxnRecurringEditResult?> _applyRecurring(
  BuildContext context, {
  required Txn txn,
  required TransferGroup? transferGroup,
  required RecurringActions recurringActions,
  required String? existingRuleId,
  required RecurringRuleVersion? existingVersion,
  required void Function()? onChanged,
  required RecurringPlanMode mode,
  bool edit = false,
}) async {
  final current = existingVersion;
  final params = await showRecurringParamsDialog(
    context,
    mode: mode,
    anchor: txn.occurredAt,
    now: DateTime.now(),
    initial: current == null
        ? null
        : RecurringParamsInput(
            recurrence: current.recurrence,
            firstDueAt: current.effectiveFrom,
            endDate: current.endDate,
          ),
  );
  if (params == null || !context.mounted) return null;
  // 分期是固定期数的拆分：每期金额由总金额除以期数得到，而不是把整笔
  // 重复 N 次。周期事件仍按期复制这笔流水。
  final amountCents = mode == RecurringPlanMode.installment
      ? _installmentAmountCents(txn.amountCents, params)
      : txn.amountCents;
  final input = _recurringFromTxn(
    txn,
    transferGroup,
    params,
    amountCents: amountCents,
  );
  final version = RecurringRuleVersion(
    effectiveFrom: params.firstDueAt,
    kind: input.kind,
    title: input.title,
    amount: AmountPolicy.fixed(input.amountCents),
    recurrence: params.recurrence,
    timingCertainty: TimingCertainty.fixed,
    categoryId: input.categoryId,
    accountId: input.accountId,
    fromAccountId: input.fromAccountId,
    toAccountId: input.toAccountId,
    advanceId: input.advanceId,
    principalCents: input.principalCents,
    endDate: params.endDate,
    sourceTxnId: input.sourceTxnId,
  );
  try {
    if (edit && existingRuleId != null) {
      await recurringActions.revise(existingRuleId, input);
      onChanged?.call();
      if (!context.mounted) return null;
      _snack(context, '已更新周期：${recurringRuleLabel(version)}');
      return TxnRecurringEditResult(ruleId: existingRuleId, version: version);
    }
    final ruleId = await recurringActions.createFromTxn(input);
    onChanged?.call();
    if (!context.mounted) return null;
    _snack(context, '已创建周期计划：${recurringRuleLabel(version)}');
    return TxnRecurringEditResult(ruleId: ruleId, version: version);
  } catch (error) {
    if (context.mounted) _snack(context, '${edit ? '更新' : '创建'}周期失败：$error');
    return null;
  }
}

Future<TxnRecurringEditResult?> _stopRecurring(
  BuildContext context, {
  required String? ruleId,
  required RecurringActions recurringActions,
  required void Function()? onChanged,
}) async {
  if (ruleId == null) return null;
  try {
    await recurringActions.stop(ruleId, effectiveFrom: DateTime.now());
    onChanged?.call();
    if (!context.mounted) return null;
    _snack(context, '已停止周期，这笔流水回到一次性');
    return const TxnRecurringEditResult();
  } catch (error) {
    if (context.mounted) _snack(context, '停止周期失败：$error');
    return null;
  }
}

/// 分期每期金额：总金额按期数均摊，向上取整到分；
/// 只有一期或没有固定结束日时，仍然按整笔金额。
int _installmentAmountCents(int totalCents, RecurringParamsInput params) {
  final count = recurringPeriodCount(
    firstDueAt: params.firstDueAt,
    recurrence: params.recurrence,
    endDate: params.endDate,
  );
  if (count <= 1) return totalCents;
  return (totalCents / count).ceil();
}

RecurringFromTxn _recurringFromTxn(
  Txn txn,
  TransferGroup? transferGroup,
  RecurringParamsInput params, {
  required int amountCents,
}) {
  final advanceId = txn.advanceId;
  // 待收 / 待还的流水落到归还期次上：方向跟着欠条走，分期冲的是欠条本金。
  // 账户之间的补回腿仍按资金转移处理，不挂归还期次。
  final externalAdvance = txnIsExternalAdvance(txn);
  final kind = externalAdvance
      ? (txn.advanceKind == AdvanceKind.debt
            ? PlanKind.payable
            : PlanKind.receivable)
      : planKindOfTxnFlow(txn.flow)!;
  final isTransfer = kind == PlanKind.transfer;
  final title = txn.displayTitle.trim();
  return RecurringFromTxn(
    kind: kind,
    title: title.isNotEmpty
        ? title
        : switch (kind) {
            PlanKind.income => '周期收入',
            PlanKind.transfer => '周期转移',
            PlanKind.receivable || PlanKind.payable => '归还',
            _ => '周期支出',
          },
    amountCents: amountCents,
    sourceTxnId: txn.id,
    firstDueAt: params.firstDueAt,
    recurrence: params.recurrence,
    endDate: params.endDate,
    categoryId: kind.isIncomeExpense ? txn.categoryId : null,
    // 归还期次不预设收付账户，由往来计划里再选；转移用整组的两端。
    accountId: isTransfer || kind.isAdvance ? null : txn.accountId,
    fromAccountId: isTransfer ? transferGroup?.fromAccountId : null,
    toAccountId: isTransfer ? transferGroup?.toAccountId : null,
    advanceId: kind.isAdvance ? advanceId : null,
  );
}

// ---------------------------------------------------------------------------
// 删除。
// ---------------------------------------------------------------------------

/// 删除前的确认框；确认并删除成功返回 true。
Future<bool> confirmDeleteTxn(
  BuildContext context, {
  required Txn txn,
  required bool isTransfer,
  required Future<void> Function() delete,
  required void Function()? onChanged,
}) async {
  final confirmed = await showLedgerDialog<bool>(
    context: context,
    builder: (dialogContext) => LedgerFormDialog(
      title: Text(isTransfer ? '删除这笔资金转移？' : '删除这笔流水？'),
      confirmLabel: '删除',
      destructive: true,
      onConfirm: () => Navigator.of(dialogContext).pop(true),
      child: Text(
        isTransfer
            ? '转出与转入两侧会一起删除，原账单不受影响。'
            : '${txn.displayTitle.isEmpty ? '这笔流水' : txn.displayTitle} · ${txnAmountText(txn)}\n'
                  '删除后不可恢复，原账单不受影响。',
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await delete();
    onChanged?.call();
    if (!context.mounted) return true;
    _snack(context, '已删除');
    return true;
  } catch (error) {
    if (context.mounted) _snack(context, '删除失败：$error');
    return false;
  }
}

// ---------------------------------------------------------------------------
// 流水行的直接操作入口。
// ---------------------------------------------------------------------------

/// 流水行的直接编辑动作；为空的成员不显示对应入口。
final class TxnRowActions {
  const TxnRowActions({
    required this.classify,
    required this.editAmount,
    required this.markAdvance,
    required this.recurring,
    required this.delete,
    this.recurringRuleOf,
    this.showTransfer = true,
  });

  /// 点主 icon：改记法与分类。
  final Future<void> Function(Txn txn) classify;

  /// 点金额：直接改金额。
  final Future<void> Function(Txn txn) editAmount;

  /// 标记待收（支出）或待还（收入）；仅普通收支可标记。
  final Future<void> Function(Txn txn) markAdvance;

  /// 创建 / 修改这条流水挂的周期事件。
  final Future<void> Function(Txn txn, TransferGroup? group) recurring;

  /// 删除（资金转移两侧一起删）。
  final Future<void> Function(Txn txn, TransferGroup? group) delete;

  /// 这条流水已挂的周期规则；徽标亮起用。
  final RecurringRule? Function(Txn txn)? recurringRuleOf;

  /// 关闭账户功能时不提供资金转移及其两侧账户选择。
  final bool showTransfer;
}

/// 长按流水行弹出的下拉操作：修改状态（资金转移行）、待收 / 待还、周期事件、删除。
///
/// 菜单以长按点的全局坐标 [globalPosition] 为锚点向右下展开，
/// 不再用底部弹层，也不固定在行尾。取不到坐标时才退回整行右下角。
Future<void> showTxnRowActionMenu(
  BuildContext context, {
  required Txn txn,
  required TxnRowActions actions,
  TransferGroup? group,
  Offset? globalPosition,
  void Function(Txn txn, FlowKind flow)? onSetFlow,
}) async {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final payable = txn.flow == FlowKind.income;
  final advanceMarked = txn.advanceId != null;
  final canMarkAdvance =
      !advanceMarked &&
      (txn.flow == FlowKind.expense || txn.flow == FlowKind.income);
  final canRecur = txnRecurrenceEditable(txn, group, actions);
  final canSetFlow = onSetFlow != null;
  if (!canMarkAdvance && !canRecur && !canSetFlow) return;

  final position = ledgerMenuAnchor(context, globalPosition);

  PopupMenuItem<_TxnRowActionChoice> item({
    required _TxnRowActionChoice value,
    required Key key,
    required IconData icon,
    required String label,
    Color? color,
  }) {
    return PopupMenuItem<_TxnRowActionChoice>(
      key: key,
      value: value,
      height: 44,
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Text(label, style: color == null ? null : TextStyle(color: color)),
        ],
      ),
    );
  }

  PopupMenuItem<_TxnRowActionChoice> flowItem(
    FlowKind flow,
    _TxnRowActionChoice value,
  ) {
    final selected = _manualFlowOf(txn) == flow;
    return PopupMenuItem<_TxnRowActionChoice>(
      value: value,
      height: 40,
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: selected ? const Icon(Icons.check, size: 18) : null,
          ),
          const SizedBox(width: 12),
          Text(_flowMenuLabel(flow)),
        ],
      ),
    );
  }

  final choice = await showMenu<_TxnRowActionChoice>(
    context: context,
    position: position,
    constraints: const BoxConstraints(
      minWidth: 168,
      maxHeight: kLedgerMenuMaxHeight,
    ),
    items: [
      if (canSetFlow) ...[
        const PopupMenuItem<_TxnRowActionChoice>(
          enabled: false,
          height: 36,
          child: Text('修改状态'),
        ),
        flowItem(FlowKind.expense, _TxnRowActionChoice.flowExpense),
        flowItem(FlowKind.income, _TxnRowActionChoice.flowIncome),
        flowItem(FlowKind.excluded, _TxnRowActionChoice.flowExcluded),
        if (actions.showTransfer)
          flowItem(FlowKind.transfer, _TxnRowActionChoice.flowTransfer),
      ],
      if (canSetFlow && (canMarkAdvance || canRecur))
        const PopupMenuDivider(height: 8),
      if (canMarkAdvance)
        item(
          value: _TxnRowActionChoice.advance,
          key: ValueKey('txn-row-advance-${txn.id}'),
          icon: payable
              ? Icons.assignment_return_outlined
              : Icons.call_received_outlined,
          label: payable ? '待还' : '待收',
        ),
      if (canRecur)
        item(
          value: _TxnRowActionChoice.recurring,
          key: ValueKey('txn-row-recurring-${txn.id}'),
          icon: Icons.event_repeat_outlined,
          label: txnIsExternalAdvance(txn) ? '分期 / 周期事件' : '周期事件',
        ),
      if (canMarkAdvance || canRecur) const PopupMenuDivider(height: 8),
      item(
        value: _TxnRowActionChoice.delete,
        key: ValueKey('txn-row-delete-${txn.id}'),
        icon: Icons.delete_outline,
        label: '删除',
        color: colors.error,
      ),
    ],
  );
  switch (choice) {
    case _TxnRowActionChoice.flowExpense:
      onSetFlow?.call(txn, FlowKind.expense);
    case _TxnRowActionChoice.flowIncome:
      onSetFlow?.call(txn, FlowKind.income);
    case _TxnRowActionChoice.flowExcluded:
      onSetFlow?.call(txn, FlowKind.excluded);
    case _TxnRowActionChoice.flowTransfer:
      onSetFlow?.call(txn, FlowKind.transfer);
    case _TxnRowActionChoice.advance:
      await actions.markAdvance(txn);
    case _TxnRowActionChoice.recurring:
      await actions.recurring(txn, group);
    case _TxnRowActionChoice.delete:
      await actions.delete(txn, group);
    case null:
      break;
  }
}

enum _TxnRowActionChoice {
  flowExpense,
  flowIncome,
  flowExcluded,
  flowTransfer,
  advance,
  recurring,
  delete,
}

/// 菜单里的手动状态；理财申赎等仍由自动分类给出，不显示勾选。
FlowKind? _manualFlowOf(Txn txn) => switch (txn.flow) {
  FlowKind.expense => FlowKind.expense,
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  FlowKind.transfer => FlowKind.transfer,
  _ => null,
};

String _flowMenuLabel(FlowKind flow) => switch (flow) {
  FlowKind.expense => '支出',
  FlowKind.income => '收入',
  FlowKind.excluded => '不计入',
  FlowKind.transfer => '资金转移',
  _ => flow.name,
};

/// 这条流水是否挂在对外待收 / 待还的欠条上。
/// 账户之间的补回腿也带 advanceId，但它们按资金转移处理。
bool txnIsExternalAdvance(Txn txn) =>
    txn.advanceId != null &&
    txn.advanceKind != null &&
    txn.advanceKind != AdvanceKind.internalTransfer;

/// 这条流水能否在行内发起周期事件编辑。
bool txnRecurrenceEditable(
  Txn txn,
  TransferGroup? group,
  TxnRowActions? actions,
) {
  if (actions == null) return false;
  // 待收 / 待还的流水直接挂到欠条的归还期次上，不受流水类型限制。
  if (txnIsExternalAdvance(txn)) return true;
  final kind = planKindOfTxnFlow(txn.flow);
  if (kind == null) return false;
  // 转移要从整组拿转出与转入账户；组不存在时组不成转移。
  if (kind == PlanKind.transfer && group == null) return false;
  return true;
}

/// 一笔流水能否继续规划为分期。
///
/// 待收 / 待还继续挂在对外欠条上；普通收支可以把这笔流水当作模板，
/// 生成未来固定期数的分期计划。资金转移和不计入没有分期含义。
bool txnAllowsInstallment(LedgerView view, Txn txn) {
  if (txnIsExternalAdvance(txn)) return true;
  final kind = planKindOfTxnFlow(txn.flow);
  return kind != null && kind != PlanKind.transfer;
}

/// 这条流水是否已挂在未停止的周期规则上。
bool txnHasRecurringRule(Txn txn, TxnRowActions? actions) {
  final ruleOf = actions?.recurringRuleOf;
  if (ruleOf == null) return false;
  final rule = ruleOf(txn);
  return rule != null && rule.stoppedFrom == null;
}
