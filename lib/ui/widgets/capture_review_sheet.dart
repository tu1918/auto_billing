import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/edit_txn.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_picker.dart';
import 'category_picker_sheet.dart';
import 'ledger_dropdown.dart';
import 'ledger_glass_card.dart';
import 'ledger_money_text.dart';
import 'ledger_modal_sheet.dart';
import 'recurring_params_dialog.dart';
import 'source_badge.dart';
import 'txn_edit_sheets.dart';

/// 截图识别后的待入账卡片。所有确认动作走 [EditTxnUseCase]，并在同一次
/// 写入里完成复核标记，避免只补了账户却从列表消失。
Future<void> showCaptureReviewSheet(
  BuildContext context, {
  required LedgerSession session,
  required EditTxnUseCase editTxn,
  required bool accountTrackingEnabled,
  VoidCallback? onChanged,
  AdvanceActions? advanceActions,
  RecurringActions? recurringActions,
}) {
  return showLedgerModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => CaptureReviewSheet(
      session: session,
      editTxn: editTxn,
      accountTrackingEnabled: accountTrackingEnabled,
      onChanged: onChanged,
      advanceActions: advanceActions,
      recurringActions: recurringActions,
    ),
  );
}

final class CaptureReviewSheet extends StatefulWidget {
  const CaptureReviewSheet({
    super.key,
    required this.session,
    required this.editTxn,
    required this.accountTrackingEnabled,
    this.onChanged,
    this.advanceActions,
    this.recurringActions,
  });

  final LedgerSession session;
  final EditTxnUseCase editTxn;
  final bool accountTrackingEnabled;
  final VoidCallback? onChanged;
  final AdvanceActions? advanceActions;
  final RecurringActions? recurringActions;

  @override
  State<CaptureReviewSheet> createState() => _CaptureReviewSheetState();
}

class _CaptureReviewSheetState extends State<CaptureReviewSheet> {
  late final List<Txn> _items = List.of(widget.session.view.captureReviewTxns);
  final Map<String, GlobalKey<_CaptureReviewCardState>> _cardKeys = {};

  GlobalKey<_CaptureReviewCardState> _cardKey(String txnId) =>
      _cardKeys.putIfAbsent(txnId, () => GlobalKey<_CaptureReviewCardState>());

  void _sessionChanged() {
    setState(() {
      _items
        ..clear()
        ..addAll(widget.session.view.captureReviewTxns);
      _cardKeys.removeWhere(
        (txnId, _) => !_items.any((txn) => txn.id == txnId),
      );
    });
    widget.onChanged?.call();
  }

  void _remove(String txnId) {
    setState(() {
      _items.removeWhere((txn) => txn.id == txnId);
      _cardKeys.remove(txnId);
    });
    widget.onChanged?.call();
  }

  Future<bool> _confirmForSwipe(Txn txn) async {
    final state = _cardKey(txn.id).currentState;
    if (state == null) return false;
    return state.confirm(notify: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LedgerModalSheet(
      title: '待入账',
      subtitle: _items.isEmpty ? '截图识别结果已全部处理' : '左右滑入账，或点开卡片补全',
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: _items.isEmpty
              ? colors.surfaceContainerHigh
              : colors.tertiaryContainer,
          borderRadius: context.ledgerShapes.chipRadius,
        ),
        child: Text(
          '${_items.length} 笔',
          style: theme.textTheme.labelMedium?.copyWith(
            color: _items.isEmpty
                ? colors.onSurfaceVariant
                : colors.onTertiaryContainer,
          ),
        ),
      ),
      maxHeightFactor: 0.92,
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_items.isEmpty ? '完成' : '稍后处理'),
          ),
          const Spacer(),
          if (_items.isNotEmpty)
            Text(
              '关闭后仍会保留在待入账',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
      child: _items.isEmpty
          ? const _ReviewEmptyState()
          : _CaptureReviewDeck(
              items: _items,
              sheet: widget,
              onSessionChanged: _sessionChanged,
              cardKeyOf: _cardKey,
              confirmBySwipe: _confirmForSwipe,
              onCompleted: (txn) => _remove(txn.id),
            ),
    );
  }
}

final class _ReviewEmptyState extends StatelessWidget {
  const _ReviewEmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44),
      child: Column(
        children: [
          Icon(
            Icons.task_alt_rounded,
            size: 44,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text('没有待入账流水', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '新的截图识别完成后会出现在这里。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 待入账的卡片叠放。只有最上层可交互；左右滑动按当前字段直接入账。
final class _CaptureReviewDeck extends StatelessWidget {
  const _CaptureReviewDeck({
    required this.items,
    required this.cardKeyOf,
    required this.sheet,
    required this.onSessionChanged,
    required this.confirmBySwipe,
    required this.onCompleted,
  });

  final List<Txn> items;
  final CaptureReviewSheet sheet;
  final VoidCallback onSessionChanged;
  final GlobalKey<_CaptureReviewCardState> Function(String txnId) cardKeyOf;
  final Future<bool> Function(Txn txn) confirmBySwipe;
  final ValueChanged<Txn> onCompleted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final peekCount = math.min(2, items.length - 1);
    final height = math.min(620.0, MediaQuery.sizeOf(context).height * 0.62);

    return SizedBox(
      height: math.max(420.0, height),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var index = peekCount; index >= 1; index--)
            Positioned(
              left: 16.0 * index,
              right: 16.0 * index,
              top: 14.0 * index,
              bottom: 0,
              child: IgnorePointer(child: _DeckPreviewCard(txn: items[index])),
            ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: peekCount > 0 ? 18 : 0,
            child: Dismissible(
              key: ValueKey('capture-review-card-${items.first.id}'),
              direction: DismissDirection.horizontal,
              confirmDismiss: (_) => confirmBySwipe(items.first),
              onDismissed: (_) => onCompleted(items.first),
              background: _SwipeBackground(
                color: colors.primary,
                icon: Icons.check_rounded,
                label: '右滑入账',
                alignment: Alignment.centerLeft,
              ),
              secondaryBackground: _SwipeBackground(
                color: colors.primary,
                icon: Icons.check_rounded,
                label: '左滑入账',
                alignment: Alignment.centerRight,
              ),
              child: _CaptureReviewCard(
                key: cardKeyOf(items.first.id),
                sheet: sheet,
                txn: items.first,
                onCompleted: () => onCompleted(items.first),
                onSessionChanged: onSessionChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _DeckPreviewCard extends StatelessWidget {
  const _DeckPreviewCard({required this.txn});

  final Txn txn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final direction = txn.direction == Direction.inflow ? '+¥ ' : '-¥ ';

    return Opacity(
      opacity: 0.62,
      child: LedgerGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  txn.displayTitle.trim().isEmpty ? '截图识别流水' : txn.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              LedgerMoneyText(
                txn.amountCents,
                prefix: direction,
                size: 14,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.color,
    required this.icon,
    required this.label,
    required this.alignment,
  });

  final Color color;
  final IconData icon;
  final String label;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shapes = context.ledgerShapes;
    return Container(
      decoration: BoxDecoration(color: color, borderRadius: shapes.cardRadius),
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: colors.onPrimary),
          const SizedBox(width: 8),
          Text(
            label,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: colors.onPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

final class _CaptureReviewCard extends StatefulWidget {
  const _CaptureReviewCard({
    super.key,
    required this.sheet,
    required this.txn,
    this.onCompleted,
    this.onSessionChanged,
  });

  final CaptureReviewSheet sheet;
  final Txn txn;
  final VoidCallback? onCompleted;
  final VoidCallback? onSessionChanged;

  @override
  State<_CaptureReviewCard> createState() => _CaptureReviewCardState();
}

class _CaptureReviewCardState extends State<_CaptureReviewCard> {
  static const _unselectedBudget = '__unselected-budget__';

  late final TextEditingController _counterparty = TextEditingController(
    text: widget.txn.counterparty,
  );

  /// 页面模板（如「支付宝支付页面」「手动截图页面」）不是用途说明，
  /// 编辑时直接清空；有语义的说明保留，避免用户反复删除。
  late final TextEditingController _description = TextEditingController(
    text: _meaningfulDescription(widget.txn.description),
  );

  late int _amountCents = widget.txn.amountCents;
  late String _accountId = widget.txn.accountId ?? '';
  late String? _categoryId = widget.txn.categoryId;
  bool _saving = false;

  @override
  void dispose() {
    _counterparty.dispose();
    _description.dispose();
    super.dispose();
  }

  CaptureReviewSheet get _sheet => widget.sheet;

  /// [notify] 为 false 时由 Dismissible 在滑动动画结束后统一移除，
  /// 避免 confirm 和 dismiss 同时改列表。
  Future<bool> confirm({bool notify = true}) async {
    if (_saving) return false;
    final txn = widget.txn;
    final sheet = _sheet;
    final accountId = _accountId;
    if (sheet.accountTrackingEnabled && accountId.isEmpty) {
      _message('请选择入账账户');
      return false;
    }
    setState(() => _saving = true);
    try {
      await sheet.editTxn(
        txnId: txn.id,
        amountCents: _amountCents == txn.amountCents ? null : _amountCents,
        accountId: sheet.accountTrackingEnabled ? accountId : null,
        counterparty: _counterparty.text.trim(),
        description: _description.text.trim(),
        categoryId: _categoryId,
        clearCategory: _categoryId == null,
        completeReview: true,
      );
      if (notify) widget.onCompleted?.call();
      return true;
    } catch (error) {
      if (mounted) _message('确认入账失败：$error');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  CategoryKind? get _categoryKind => switch (widget.txn.flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => null,
  };

  PlanDirection get _budgetDirection => widget.txn.direction == Direction.inflow
      ? PlanDirection.inflow
      : PlanDirection.outflow;

  /// 预算和流水之间当前用类目归属建立关系。这里只列与方向一致的类目预算；
  /// 选择预算就是把这笔流水归到该预算的类目范围。
  List<BudgetEnvelope> get _budgetOptions {
    final tree = _sheet.session.view.categories;
    final options = <BudgetEnvelope>[];
    final seen = <String>{};
    for (final envelope in _sheet.session.budgetNow.envelopes) {
      final categoryId = envelope.categoryId;
      if (envelope.direction != _budgetDirection) continue;
      if (envelope.scope != BudgetScope.category ||
          categoryId == null ||
          !seen.add(categoryId)) {
        continue;
      }
      final node = tree.byId(categoryId);
      if (node == null || node.kind != _categoryKind) continue;
      options.add(envelope);
    }
    return options;
  }

  String? get _matchedBudgetCategoryId {
    final tree = _sheet.session.view.categories;
    for (final envelope in _budgetOptions) {
      final budgetId = envelope.categoryId;
      if (budgetId == null) continue;
      var current = tree.byId(_categoryId);
      final seen = <String>{};
      while (current != null && seen.add(current.id)) {
        if (current.id == budgetId) return budgetId;
        current = tree.byId(current.parentId);
      }
    }
    return null;
  }

  Future<void> _pickCategory() async {
    final kind = _categoryKind;
    if (kind == null) return;
    final choice = await showCategoryPicker(
      context,
      tree: _sheet.session.view.categories,
      kind: kind,
      selectedId: _categoryId,
    );
    if (choice == null || !mounted) return;
    setState(() => _categoryId = choice.id);
  }

  void _selectBudget(String? value) {
    if (value == null) return;
    final tree = _sheet.session.view.categories;
    if (value == _unselectedBudget) {
      setState(() => _categoryId = null);
      return;
    }
    final node = tree.byId(value);
    if (node == null || node.kind != _categoryKind) return;
    setState(() => _categoryId = value);
  }

  Future<void> _editAmount() async {
    final value = await showTxnTextFieldSheet(
      context,
      title: '修改金额',
      label: '金额（元）',
      initial: Money(widget.txn.amountCents).toString(),
      hint: '例如 12.50',
      prefixText: '¥ ',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
    );
    if (value == null || !mounted) return;
    final amount = Money.tryParse(value);
    if (amount == null || amount.cents <= 0) {
      _message('金额需要大于 0');
      return;
    }
    setState(() => _amountCents = amount.cents);
  }

  Future<void> _markPayable() async {
    final txn = widget.txn;
    final sheet = _sheet;
    final actions = sheet.advanceActions;
    if (actions == null || txn.advanceId != null) return;
    final ok = await markTxnAdvance(
      context,
      txn: txn,
      view: sheet.session.view,
      payable: true,
      advanceActions: actions,
      onChanged: null,
    );
    if (ok && mounted) widget.onSessionChanged?.call();
  }

  Future<void> _setInstallment() async {
    final txn = widget.txn;
    final sheet = _sheet;
    final actions = sheet.recurringActions;
    if (actions == null) return;
    final rule = actions.ruleOf?.call(txn);
    final existingVersion = rule?.versionAt(txn.occurredAt);
    await editTxnRecurring(
      context,
      txn: txn,
      transferGroup: null,
      recurringActions: actions,
      existingRuleId: rule?.id,
      existingVersion: existingVersion,
      onChanged: null,
      allowInstallment: txnAllowsInstallment(sheet.session.view, txn),
    );
    widget.onSessionChanged?.call();
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _meaningfulDescription(String description) {
    final value = description.trim();
    if (value.isEmpty) return value;
    if (value == '支付页面' ||
        value == '手动截图' ||
        value == '截图识别流水' ||
        (value.endsWith('页面') &&
            (value.contains('支付') || value.contains('截图')))) {
      return '';
    }
    return value;
  }

  String _sourceLabel(Txn txn) {
    if (txn.sources.contains(TxnSource.page)) {
      final platform = txn.platforms.firstOrNull;
      return switch (platform) {
        TxnPlatform.wechat => '微信支付页面',
        TxnPlatform.alipay => '支付宝支付页面',
        TxnPlatform.manual => '手动截图页面',
        _ => '支付页面记账',
      };
    }
    return fullSourcesLabel(txn.sources);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final txn = widget.txn;
    final sheet = _sheet;
    final categoryKind = _categoryKind;
    final date = txn.occurredAt;
    final source = _sourceLabel(txn);
    final categoryPath = sheet.session.view.categories.pathOf(_categoryId);
    final accountId = _accountId;
    final accountOptions = [
      for (final account in sheet.session.view.accounts)
        if (!account.deleted) LedgerAccountOption.account(account),
    ];
    final canMarkPayable =
        sheet.advanceActions != null &&
        txn.advanceId == null &&
        txn.flow == FlowKind.income;
    final canSetInstallment =
        sheet.recurringActions != null &&
        txnAllowsInstallment(sheet.session.view, txn);
    final showMoreMenu = canMarkPayable || canSetInstallment;

    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          key: ValueKey('capture-review-amount-${txn.id}'),
                          onTap: _saving ? null : _editAmount,
                          borderRadius: context.ledgerShapes.chipRadius,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${txn.direction == Direction.inflow ? '+' : '-'}'
                                  '¥ ${Money(_amountCents)}',
                                  style: theme.textTheme.headlineSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.edit_outlined,
                                  size: 18,
                                  color: colors.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${date.month}月${date.day}日 '
                          '${date.hour.toString().padLeft(2, '0')}:'
                          '${date.minute.toString().padLeft(2, '0')} · $source',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showMoreMenu) ...[
                    const SizedBox(width: 6),
                    LedgerPopupMenu<String>(
                      tooltip: '更多操作',
                      icon: const Icon(Icons.more_horiz),
                      onSelected: (value) {
                        if (value == 'payable') {
                          unawaited(_markPayable());
                        } else if (value == 'installment') {
                          unawaited(_setInstallment());
                        }
                      },
                      itemBuilder: (context) => [
                        if (canMarkPayable)
                          const PopupMenuItem<String>(
                            key: ValueKey('capture-review-payable'),
                            value: 'payable',
                            height: 44,
                            child: Row(
                              children: [
                                Icon(
                                  Icons.assignment_return_outlined,
                                  size: 20,
                                ),
                                SizedBox(width: 12),
                                Text('标记待还'),
                              ],
                            ),
                          ),
                        if (canSetInstallment)
                          const PopupMenuItem<String>(
                            key: ValueKey('capture-review-installment'),
                            value: 'installment',
                            height: 44,
                            child: Row(
                              children: [
                                Icon(Icons.view_timeline_outlined, size: 20),
                                SizedBox(width: 12),
                                Text('设分期'),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              if (categoryKind != null) ...[
                OutlinedButton(
                  key: ValueKey('capture-review-category-${txn.id}'),
                  onPressed: _pickCategory,
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.category_outlined, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '类目',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              categoryPath ?? '未分类',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                LedgerSelect<String?>(
                  key: ValueKey('capture-review-budget-${txn.id}'),
                  initialValue: _matchedBudgetCategoryId ?? _unselectedBudget,
                  items: [
                    for (final envelope in _budgetOptions)
                      if (envelope.categoryId != null)
                        LedgerSelectItem(
                          value: envelope.categoryId!,
                          label:
                              sheet.session.view.categories.pathOf(
                                envelope.categoryId,
                              ) ??
                              '预算类目',
                        ),
                    const LedgerSelectItem(
                      value: _unselectedBudget,
                      label: '未分类（计入总预算）',
                    ),
                  ],
                  onChanged: _selectBudget,
                  decoration: const InputDecoration(
                    labelText: '预算',
                    prefixIcon: Icon(Icons.savings_outlined),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: ValueKey('capture-review-counterparty-${txn.id}'),
                controller: _counterparty,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '对方',
                  hintText: '商户、收款人或转账对象',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: ValueKey('capture-review-description-${txn.id}'),
                controller: _description,
                minLines: 1,
                maxLines: 2,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: '说明',
                  hintText: '可选，写清楚用途',
                  prefixIcon: Icon(Icons.notes_outlined),
                ),
              ),
              if (sheet.accountTrackingEnabled) ...[
                const SizedBox(height: 12),
                LedgerAccountPicker(
                  controlKey: ValueKey('capture-review-account-${txn.id}'),
                  fieldLabel: '入账账户',
                  options: accountOptions,
                  value: accountId,
                  unselectedLabel: '请选择入账账户',
                  unselectedSubtitle: accountOptions.isEmpty
                      ? '还没有可用账户'
                      : '点击选择资金原来所在的账户',
                  onChanged: (value) => setState(() => _accountId = value),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                key: ValueKey('capture-review-confirm-${txn.id}'),
                onPressed: _saving
                    ? null
                    : () async {
                        final ok = await confirm();
                        if (ok && mounted) sheet.onChanged?.call();
                      },
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(_saving ? '正在入账…' : '确认入账'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
