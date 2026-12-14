import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/edit_txn.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'account_picker.dart';
import 'category_picker_sheet.dart';
import 'ledger_glass_card.dart';
import 'ledger_money_text.dart';
import 'ledger_modal_sheet.dart';
import 'source_badge.dart';
import 'txn_visuals.dart';

/// 截图识别后的待入账卡片。所有确认动作走 [EditTxnUseCase]，并在同一次
/// 写入里完成复核标记，避免只补了账户却从列表消失。
Future<void> showCaptureReviewSheet(
  BuildContext context, {
  required LedgerSession session,
  required EditTxnUseCase editTxn,
  required bool accountTrackingEnabled,
  VoidCallback? onChanged,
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
  });

  final LedgerSession session;
  final EditTxnUseCase editTxn;
  final bool accountTrackingEnabled;
  final VoidCallback? onChanged;

  @override
  State<CaptureReviewSheet> createState() => _CaptureReviewSheetState();
}

class _CaptureReviewSheetState extends State<CaptureReviewSheet> {
  late List<Txn> _items = List.of(widget.session.view.captureReviewTxns);

  void _remove(String txnId) {
    setState(() {
      _items.removeWhere((txn) => txn.id == txnId);
    });
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LedgerModalSheet(
      title: '待入账',
      subtitle: _items.isEmpty ? '截图识别结果已全部处理' : '截图已识别，补全剩余信息后确认入账',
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
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < _items.length; index++) ...[
                  _CaptureReviewCard(
                    key: ValueKey('capture-review-${_items[index].id}'),
                    txn: _items[index],
                    session: widget.session,
                    editTxn: widget.editTxn,
                    accountTrackingEnabled: widget.accountTrackingEnabled,
                    onCompleted: () => _remove(_items[index].id),
                  ),
                  if (index != _items.length - 1) const SizedBox(height: 12),
                ],
              ],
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

final class _CaptureReviewCard extends StatefulWidget {
  const _CaptureReviewCard({
    super.key,
    required this.txn,
    required this.session,
    required this.editTxn,
    required this.accountTrackingEnabled,
    required this.onCompleted,
  });

  final Txn txn;
  final LedgerSession session;
  final EditTxnUseCase editTxn;
  final bool accountTrackingEnabled;
  final VoidCallback onCompleted;

  @override
  State<_CaptureReviewCard> createState() => _CaptureReviewCardState();
}

class _CaptureReviewCardState extends State<_CaptureReviewCard> {
  late final TextEditingController _counterparty = TextEditingController(
    text: widget.txn.counterparty,
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.txn.description,
  );
  late String _accountId = widget.txn.accountId ?? '';
  late String? _categoryId = widget.txn.categoryId;
  bool _saving = false;

  CategoryKind? get _categoryKind => switch (widget.txn.flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => null,
  };

  @override
  void dispose() {
    _counterparty.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickCategory() async {
    final kind = _categoryKind;
    if (kind == null) return;
    final choice = await showCategoryPicker(
      context,
      tree: widget.session.view.categories,
      kind: kind,
      selectedId: _categoryId,
    );
    if (choice == null || !mounted) return;
    setState(() => _categoryId = choice.id);
  }

  Future<void> _confirm() async {
    if (_saving) return;
    final accountId = _accountId.trim();
    if (widget.accountTrackingEnabled && accountId.isEmpty) {
      _message('请选择入账账户');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.editTxn(
        txnId: widget.txn.id,
        accountId: widget.accountTrackingEnabled ? accountId : null,
        counterparty: _counterparty.text.trim(),
        description: _description.text.trim(),
        categoryId: _categoryId,
        clearCategory: _categoryId == null,
        completeReview: true,
      );
      if (!mounted) return;
      widget.onCompleted();
    } catch (error) {
      if (mounted) _message('确认入账失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final txn = widget.txn;
    final source = fullSourcesLabel(txn.sources);
    final categoryPath = widget.session.view.categories.pathOf(_categoryId);
    final accountOptions = [
      for (final account in widget.session.view.accounts)
        if (!account.deleted) LedgerAccountOption.account(account),
    ];
    final categoryKind = _categoryKind;
    final date = txn.occurredAt;

    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: colors.tertiaryContainer,
                    borderRadius: context.ledgerShapes.circular(13),
                  ),
                  child: Icon(
                    txnIconOf(txn),
                    color: colors.onTertiaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        txn.displayTitle.trim().isEmpty
                            ? '截图识别流水'
                            : txn.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${date.month}月${date.day}日 '
                        '${date.hour.toString().padLeft(2, '0')}:'
                        '${date.minute.toString().padLeft(2, '0')}'
                        ' · ${source.isEmpty ? '支付页面记账' : source}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                LedgerMoneyText(
                  txn.amountCents,
                  prefix: txn.direction == Direction.inflow ? '+¥ ' : '-¥ ',
                  color: txn.direction == Direction.inflow
                      ? colors.primary
                      : colors.onSurface,
                  size: 18,
                ),
              ],
            ),
            const SizedBox(height: 16),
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
                hintText: '这笔钱花在哪里',
                prefixIcon: Icon(Icons.notes_outlined),
              ),
            ),
            if (widget.accountTrackingEnabled) ...[
              const SizedBox(height: 12),
              LedgerAccountPicker(
                controlKey: ValueKey('capture-review-account-${txn.id}'),
                fieldLabel: '入账账户',
                options: accountOptions,
                value: _accountId,
                unselectedLabel: '请选择入账账户',
                unselectedSubtitle: accountOptions.isEmpty
                    ? '还没有可用账户'
                    : '点击选择资金原来所在的账户',
                onChanged: (value) => setState(() => _accountId = value),
              ),
            ],
            if (categoryKind != null) ...[
              const SizedBox(height: 12),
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
                    const Icon(Icons.account_tree_outlined, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '预算 / 类目',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            categoryPath ?? '未分类（计入总预算）',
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
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: context.ledgerShapes.chipRadius,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_outlined,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '来源：${source.isEmpty ? '支付页面记账' : source}'
                      '（由截图证据确定）',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              key: ValueKey('capture-review-confirm-${txn.id}'),
              onPressed: _saving ? null : _confirm,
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
    );
  }
}
