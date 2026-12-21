import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../txn_filter.dart';
import 'ledger_dropdown.dart';
import 'txn_day_section.dart' show txnPlatformLabel;

/// 液态玻璃筛选弹窗里的筛选面板。
///
/// 时间、平台、类目各自是一枚下拉：点开一层菜单挑一项，而不是把所有
/// 选项铺成一行排片。三者共用 [TxnFilterController]；选择后立即生效，
/// 弹窗保持打开以便连续调整多个维度，点“完成”、再次点顶栏筛选按钮或
/// 点弹窗外部即可收起。
final class TxnFilterPanel extends StatefulWidget {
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
  State<TxnFilterPanel> createState() => _TxnFilterPanelState();
}

class _TxnFilterPanelState extends State<TxnFilterPanel> {
  /// 下拉里代表“不限”的选项值。
  static const _allId = 'all';

  /// 时间下拉里「自定义」的临时选择：日期范围没选成时退回原来的条件。
  String? _timeDraft;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final theme = Theme.of(context);
          final filter = widget.controller.filter;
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
                    if (widget.controller.hasActiveFilter)
                      _headerAction(
                        context,
                        key: const ValueKey('txn-filter-reset'),
                        label: '清除',
                        onPressed: widget.controller.reset,
                      ),
                    if (widget.onClose != null)
                      _headerAction(
                        context,
                        key: const ValueKey('txn-filter-done'),
                        label: '完成',
                        onPressed: widget.onClose!,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                _FilterRow(
                  label: '时间',
                  childBuilder: (context, width) => LedgerSelect<String>(
                    controlKey: const ValueKey('txn-filter-time'),
                    menuWidth: width,
                    initialValue: _timeDraft ?? filter.preset.name,
                    items: [
                      // 搜索页的详细筛选另有「今年 / 去年」快捷项，这里的下拉
                      // 保持首页原有的四档快捷区间加自定义。
                      for (final preset in const [
                        TxnRangePreset.all,
                        TxnRangePreset.thisMonth,
                        TxnRangePreset.lastMonth,
                        TxnRangePreset.recent90,
                        TxnRangePreset.custom,
                      ])
                        LedgerSelectItem(
                          value: preset.name,
                          label: _presetLabel(preset, filter),
                        ),
                    ],
                    onChanged: (value) => unawaited(_selectTime(value)),
                  ),
                ),
                _FilterRow(
                  label: '平台',
                  childBuilder: (context, width) => LedgerSelect<String>(
                    controlKey: const ValueKey('txn-filter-platform'),
                    menuWidth: width,
                    initialValue: filter.platform?.name ?? _allId,
                    items: [
                      const LedgerSelectItem(value: _allId, label: '全部'),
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
                        LedgerSelectItem(
                          value: platform.name,
                          label: txnPlatformLabel(platform),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      widget.controller.setPlatform(
                        value == _allId
                            ? null
                            : TxnPlatform.values.byName(value),
                      );
                    },
                  ),
                ),
                _FilterRow(
                  label: '类目',
                  childBuilder: (context, width) => LedgerSelect<String>(
                    controlKey: const ValueKey('txn-filter-category'),
                    menuWidth: width,
                    initialValue: filter.categoryId ?? _allId,
                    items: [
                      const LedgerSelectItem(value: _allId, label: '全部'),
                      const LedgerSelectItem(
                        value: TxnFilter.uncategorizedCategoryId,
                        label: '未分类',
                      ),
                      for (final option in filter.categoryOptions(
                        widget.categories,
                      ))
                        LedgerSelectItem(
                          value: option.id,
                          label: option.label,
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      widget.controller.setCategoryId(
                        value == _allId ? null : value,
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _selectTime(String? value) async {
    if (value == null) return;
    final preset = TxnRangePreset.values.byName(value);
    if (preset != TxnRangePreset.custom) {
      setState(() => _timeDraft = null);
      widget.controller.setPreset(preset);
      return;
    }

    // 自定义：先记下临时选择，日期范围没选成时退回原来的条件。
    setState(() => _timeDraft = preset.name);
    final range = await _pickCustomRange();
    if (!mounted) return;
    setState(() => _timeDraft = null);
    if (range != null) widget.controller.setCustomRange(range);
  }

  Future<DateTimeRange?> _pickCustomRange() async {
    final now = widget.now;
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange:
          widget.controller.filter.customRange ??
          DateTimeRange(
            start: today.subtract(const Duration(days: 29)),
            end: today,
          ),
      helpText: '选择流水时间范围',
      cancelText: '取消',
      confirmText: '确定',
      saveText: '确定',
    );
    if (picked == null) return null;
    return DateTimeRange(
      start: DateTime(picked.start.year, picked.start.month, picked.start.day),
      end: DateTime(
        picked.end.year,
        picked.end.month,
        picked.end.day,
        23,
        59,
        59,
        999,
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

  String _presetLabel(TxnRangePreset preset, TxnFilter filter) => switch (preset) {
    TxnRangePreset.all => '全部',
    TxnRangePreset.thisMonth => '本月',
    TxnRangePreset.lastMonth => '上月',
    TxnRangePreset.recent90 => '近 90 天',
    TxnRangePreset.thisYear => '今年',
    TxnRangePreset.lastYear => '去年',
    TxnRangePreset.custom => _customLabel(filter),
  };

  /// 自定义区间直接写出起止日期，光看「自定义」猜不出筛的是哪一段。
  String _customLabel(TxnFilter filter) {
    final range = filter.customRange;
    if (filter.preset != TxnRangePreset.custom || range == null) {
      return '自定义';
    }
    return '${_dayLabel(range.start)} - ${_dayLabel(range.end)}';
  }

  String _dayLabel(DateTime date) => '${date.month}月${date.day}日';
}

/// 一行筛选维度：左边是维度名，右边是一枚下拉。
///
/// 下拉菜单的宽度跟着触发器走，菜单和触发器左右对齐，不会比弹窗还宽。
final class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.label, required this.childBuilder});

  final String label;
  final Widget Function(BuildContext context, double width) childBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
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
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  childBuilder(context, constraints.maxWidth),
            ),
          ),
        ],
      ),
    );
  }
}
