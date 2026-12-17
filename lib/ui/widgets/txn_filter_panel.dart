import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../txn_filter.dart';
import 'txn_day_section.dart' show txnPlatformLabel;

/// 液态玻璃筛选弹窗里的筛选面板。
///
/// 时间、平台和类目共用 [TxnFilterController]；选择后立即生效，弹窗保持
/// 打开以便连续调整多个维度，点“完成”、再次点顶栏筛选按钮或点弹窗外部
/// 即可收起。
final class TxnFilterPanel extends StatelessWidget {
  const TxnFilterPanel({
    super.key,
    required this.controller,
    required this.categories,
    required this.now,
    this.onClose,
  });

  final TxnFilterController controller;
  final CategoryTree categories;
  final DateTime now;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final theme = Theme.of(context);
          final filter = controller.filter;
          return Padding(
            key: const ValueKey('txn-filter-panel'),
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('筛选', style: theme.textTheme.titleSmall),
                    const Spacer(),
                    if (controller.hasActiveFilter)
                      _headerAction(
                        context,
                        key: const ValueKey('txn-filter-reset'),
                        label: '清除',
                        onPressed: controller.reset,
                      ),
                    if (onClose != null)
                      _headerAction(
                        context,
                        key: const ValueKey('txn-filter-done'),
                        label: '完成',
                        onPressed: onClose!,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                _FilterRow(
                  label: '时间',
                  children: [
                    for (final preset in TxnRangePreset.values)
                      _chip(
                        context,
                        key: ValueKey('txn-filter-time-${preset.name}'),
                        label: _presetLabel(preset),
                        selected: filter.preset == preset,
                        onTap: () => unawaited(_selectPreset(context, preset)),
                      ),
                  ],
                ),
                _FilterRow(
                  label: '平台',
                  children: [
                    _chip(
                      context,
                      key: const ValueKey('txn-filter-platform-all'),
                      label: '全部',
                      selected: filter.platform == null,
                      onTap: () => controller.setPlatform(null),
                    ),
                    // 常用来源在前，和原先筛选卡的扫读顺序保持一致。
                    for (final platform in const [
                      TxnPlatform.alipay,
                      TxnPlatform.wechat,
                      TxnPlatform.meituan,
                      TxnPlatform.jd,
                      TxnPlatform.douyin,
                      TxnPlatform.bank,
                      TxnPlatform.manual,
                    ])
                      _chip(
                        context,
                        key: ValueKey('txn-filter-platform-${platform.name}'),
                        label: txnPlatformLabel(platform),
                        selected: filter.platform == platform,
                        onTap: () => controller.setPlatform(platform),
                      ),
                  ],
                ),
                _FilterRow(
                  label: '类目',
                  children: [
                    _chip(
                      context,
                      key: const ValueKey('txn-filter-category-all'),
                      label: '全部',
                      selected: filter.categoryId == null,
                      onTap: () => controller.setCategoryId(null),
                    ),
                    _chip(
                      context,
                      key: const ValueKey('txn-filter-category-uncategorized'),
                      label: '未分类',
                      selected:
                          filter.categoryId ==
                          TxnFilter.uncategorizedCategoryId,
                      onTap: () => controller.setCategoryId(
                        TxnFilter.uncategorizedCategoryId,
                      ),
                    ),
                    for (final option in filter.categoryOptions(categories))
                      _chip(
                        context,
                        key: ValueKey('txn-filter-category-${option.id}'),
                        label: option.label,
                        selected: filter.categoryId == option.id,
                        onTap: () => controller.setCategoryId(option.id),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _selectPreset(
    BuildContext context,
    TxnRangePreset preset,
  ) async {
    if (preset != TxnRangePreset.custom) {
      controller.setPreset(preset);
      return;
    }

    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange:
          controller.filter.customRange ??
          DateTimeRange(
            start: today.subtract(const Duration(days: 29)),
            end: today,
          ),
      helpText: '选择流水时间范围',
      cancelText: '取消',
      confirmText: '确定',
      saveText: '确定',
    );
    if (picked == null) return;

    controller.setCustomRange(
      DateTimeRange(
        start: DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        ),
        end: DateTime(
          picked.end.year,
          picked.end.month,
          picked.end.day,
          23,
          59,
          59,
          999,
        ),
      ),
    );
  }

  Widget _headerAction(
    BuildContext context, {
    required Key key,
    required String label,
    required VoidCallback onPressed,
  }) {
    return TextButton(
      key: key,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }

  String _presetLabel(TxnRangePreset preset) => switch (preset) {
    TxnRangePreset.all => '全部',
    TxnRangePreset.thisMonth => '本月',
    TxnRangePreset.lastMonth => '上月',
    TxnRangePreset.recent90 => '近 90 天',
    TxnRangePreset.custom => '自定义',
  };

  Widget _chip(
    BuildContext context, {
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        key: key,
        label: Text(label),
        labelStyle: theme.textTheme.labelMedium,
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: colors.surfaceContainerHighest.withValues(alpha: 0.28),
        selectedColor: colors.primaryContainer.withValues(alpha: 0.9),
        side: BorderSide(
          color: selected
              ? colors.primary.withValues(alpha: 0.38)
              : colors.outlineVariant.withValues(alpha: 0.42),
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

final class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 4),
              child: Row(children: children),
            ),
          ),
        ],
      ),
    );
  }
}
