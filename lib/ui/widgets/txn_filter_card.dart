import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../txn_filter.dart';
import 'ledger_glass_card.dart';
import 'txn_day_section.dart' show txnPlatformLabel;

/// 流水页筛选卡：时间 / 平台 / 类目三行快捷条件。
///
/// 明细与汇总共用同一份 [TxnFilterScope]，卡片只负责把当前条件渲染出来，
/// 并把修改动作交还宿主，切换视图时筛选条件不会重置。
final class TxnFilterHeader extends StatelessWidget {
  const TxnFilterHeader({
    super.key,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 0),
  });

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scope = TxnFilterScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: TxnFilterCard(
        filter: scope.filter,
        categories: scope.categories,
        expanded: scope.expanded,
        onToggleExpanded: scope.onToggleExpanded,
        onPresetSelected: scope.onPresetSelected,
        onPlatformSelected: scope.onPlatformSelected,
        onCategorySelected: scope.onCategorySelected,
      ),
    );
  }
}

final class TxnFilterCard extends StatelessWidget {
  const TxnFilterCard({
    super.key,
    required this.filter,
    required this.categories,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onPresetSelected,
    required this.onPlatformSelected,
    required this.onCategorySelected,
  });

  final TxnFilter filter;
  final CategoryTree categories;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final ValueChanged<TxnRangePreset> onPresetSelected;
  final ValueChanged<TxnPlatform?> onPlatformSelected;
  final ValueChanged<String?> onCategorySelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      key: const ValueKey('txn-filter-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('筛选', style: theme.textTheme.labelLarge),
                const SizedBox(width: 2),
                TextButton(
                  key: const ValueKey('txn-filter-toggle'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onToggleExpanded,
                  child: Text(expanded ? '收起' : '展开'),
                ),
              ],
            ),
            if (expanded) ...[
              _FilterRow(
                label: '时间',
                children: [
                  for (final preset in TxnRangePreset.values)
                    _chip(
                      context,
                      key: ValueKey('txn-filter-time-${preset.name}'),
                      label: _presetLabel(preset),
                      selected: filter.preset == preset,
                      onTap: () => onPresetSelected(preset),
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
                    onTap: () => onPlatformSelected(null),
                  ),
                  // 常用来源在前，和筛选卡的时间行保持同样的扫读顺序。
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
                      onTap: () => onPlatformSelected(platform),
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
                    onTap: () => onCategorySelected(null),
                  ),
                  _chip(
                    context,
                    key: const ValueKey('txn-filter-category-uncategorized'),
                    label: '未分类',
                    selected:
                        filter.categoryId == TxnFilter.uncategorizedCategoryId,
                    onTap: () =>
                        onCategorySelected(TxnFilter.uncategorizedCategoryId),
                  ),
                  for (final option in filter.categoryOptions(categories))
                    _chip(
                      context,
                      key: ValueKey('txn-filter-category-${option.id}'),
                      label: option.label,
                      selected: filter.categoryId == option.id,
                      onTap: () => onCategorySelected(option.id),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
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
      padding: const EdgeInsets.only(top: 4),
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
