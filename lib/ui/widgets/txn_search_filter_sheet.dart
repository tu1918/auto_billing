import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../txn_filter.dart';
import 'ledger_dropdown.dart';
import 'ledger_modal_sheet.dart';
import 'source_badge.dart' show sourceLabel;
import 'txn_day_section.dart' show txnPlatformLabel;

/// 搜索页用的详细筛选底部面板。
///
/// 各维度都是下拉（收支类型与账单来源是多选下拉），面板只编辑一份草稿，
/// 点「确认」才写回 [controller]；点「重置」清空草稿里的筛选条件（保留
/// 搜索词），关闭或下滑取消时不改动当前生效的条件。
Future<void> showTxnSearchFilterSheet(
  BuildContext context, {
  required TxnFilterController controller,
  required CategoryTree categories,
  required DateTime now,
}) {
  return showLedgerModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TxnSearchFilterSheet(
      controller: controller,
      categories: categories,
      now: now,
    ),
  );
}

/// 下拉里代表「不限」的选项值。
const _allId = 'all';

/// 面板里可选的平台顺序，和顶栏筛选面板保持一致。
const _platformOptions = <TxnPlatform>[
  TxnPlatform.alipay,
  TxnPlatform.wechat,
  TxnPlatform.meituan,
  TxnPlatform.jd,
  TxnPlatform.douyin,
  TxnPlatform.bank,
  TxnPlatform.manual,
];

String _presetMenuLabel(TxnRangePreset preset, TxnFilter filter) =>
    switch (preset) {
      TxnRangePreset.all => '全部',
      TxnRangePreset.thisMonth => '本月',
      TxnRangePreset.lastMonth => '上月',
      TxnRangePreset.recent90 => '近 90 天',
      TxnRangePreset.thisYear => '今年',
      TxnRangePreset.lastYear => '去年',
      TxnRangePreset.custom => _customRangeLabel(filter),
    };

/// 自定义区间直接写出起止日期，光看「自定义」猜不出筛的是哪一段。
String _customRangeLabel(TxnFilter filter) {
  final range = filter.customRange;
  if (filter.preset != TxnRangePreset.custom || range == null) {
    return '自定义';
  }
  return '${_shortDate(range.start)} - ${_shortDate(range.end)}';
}

String _shortDate(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)}';
}

final class _TxnSearchFilterSheet extends StatefulWidget {
  const _TxnSearchFilterSheet({
    required this.controller,
    required this.categories,
    required this.now,
  });

  final TxnFilterController controller;
  final CategoryTree categories;
  final DateTime now;

  @override
  State<_TxnSearchFilterSheet> createState() => _TxnSearchFilterSheetState();
}

class _TxnSearchFilterSheetState extends State<_TxnSearchFilterSheet> {
  late TxnFilter _draft = widget.controller.filter;
  late final TextEditingController _minCtrl = TextEditingController(
    text: _amountText(_draft.minAmountCents),
  );
  late final TextEditingController _maxCtrl = TextEditingController(
    text: _amountText(_draft.maxAmountCents),
  );
  String? _amountError;

  @override
  void dispose() {
    _minCtrl.dispose();
    _maxCtrl.dispose();
    super.dispose();
  }

  static String _amountText(int? cents) =>
      cents == null ? '' : (cents / 100).toStringAsFixed(2);

  static int? _parseAmountCents(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final value = double.tryParse(text);
    if (value == null || value < 0) return null;
    return (value * 100).round();
  }

  /// 以当前草稿为基础改一个或多个维度；带 clear 开关的字段允许置空。
  TxnFilter _updated({
    TxnRangePreset? preset,
    DateTimeRange? customRange,
    bool clearCustomRange = false,
    TxnPlatform? platform,
    bool clearPlatform = false,
    String? categoryId,
    bool clearCategory = false,
    Set<FlowKind>? flows,
    int? minAmountCents,
    bool clearMinAmount = false,
    int? maxAmountCents,
    bool clearMaxAmount = false,
    Set<TxnSource>? sources,
  }) {
    final f = _draft;
    return TxnFilter(
      preset: preset ?? f.preset,
      customRange: clearCustomRange ? null : (customRange ?? f.customRange),
      platform: clearPlatform ? null : (platform ?? f.platform),
      categoryId: clearCategory ? null : (categoryId ?? f.categoryId),
      query: f.query,
      flows: flows ?? f.flows,
      minAmountCents: clearMinAmount
          ? null
          : (minAmountCents ?? f.minAmountCents),
      maxAmountCents: clearMaxAmount
          ? null
          : (maxAmountCents ?? f.maxAmountCents),
      sources: sources ?? f.sources,
    );
  }

  void _resetDraft() {
    setState(() {
      _draft = TxnFilter(query: _draft.query);
      _minCtrl.clear();
      _maxCtrl.clear();
      _amountError = null;
    });
  }

  void _apply() {
    final minCents = _parseAmountCents(_minCtrl.text);
    final maxCents = _parseAmountCents(_maxCtrl.text);
    if (minCents != null && maxCents != null && minCents > maxCents) {
      setState(() => _amountError = '最低金额不能大于最高金额');
      return;
    }
    final next = _updated(
      minAmountCents: minCents,
      clearMinAmount: minCents == null,
      maxAmountCents: maxCents,
      clearMaxAmount: maxCents == null,
    );
    widget.controller.replace(next);
    Navigator.of(context).pop();
  }

  void _onAmountChanged() {
    final minCents = _parseAmountCents(_minCtrl.text);
    final maxCents = _parseAmountCents(_maxCtrl.text);
    final error =
        minCents != null && maxCents != null && minCents > maxCents
        ? '最低金额不能大于最高金额'
        : null;
    if (error != _amountError) setState(() => _amountError = error);
  }

  Future<void> _pickDate({required bool isStart}) async {
    final now = widget.now;
    final current = _draft.customRange;
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDate: (isStart ? current?.start : current?.end) ?? today,
      helpText: isStart ? '选择起始日期' : '选择截止日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) return;
    final day = DateTime(picked.year, picked.month, picked.day);
    var startDay = isStart ? day : (current?.start ?? day);
    var endDay = isStart ? (current?.end ?? day) : day;
    startDay = DateTime(startDay.year, startDay.month, startDay.day);
    endDay = DateTime(endDay.year, endDay.month, endDay.day);
    if (endDay.isBefore(startDay)) {
      if (isStart) {
        endDay = startDay;
      } else {
        startDay = endDay;
      }
    }
    final range = DateTimeRange(
      start: startDay,
      end: DateTime(endDay.year, endDay.month, endDay.day, 23, 59, 59, 999),
    );
    setState(
      () => _draft = _updated(
        preset: TxnRangePreset.custom,
        customRange: range,
      ),
    );
  }

  void _selectTime(String? value) {
    if (value == null) return;
    final preset = TxnRangePreset.values.byName(value);
    setState(() {
      if (preset == TxnRangePreset.custom) {
        _draft = _updated(preset: TxnRangePreset.custom);
      } else {
        _draft = _updated(preset: preset, clearCustomRange: true);
      }
    });
  }

  void _selectCategory(String? value) {
    if (value == null) return;
    setState(() {
      _draft = value == _allId
          ? _updated(clearCategory: true)
          : _updated(categoryId: value);
    });
  }

  void _selectPlatform(String? value) {
    if (value == null) return;
    setState(() {
      _draft = value == _allId
          ? _updated(clearPlatform: true)
          : _updated(platform: TxnPlatform.values.byName(value));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final filter = _draft;
    return LedgerModalSheet(
      key: const ValueKey('txn-search-filter-sheet'),
      title: '筛选',
      trailing: IconButton(
        key: const ValueKey('txn-search-filter-close'),
        tooltip: '关闭',
        onPressed: () => Navigator.of(context).pop(),
        icon: const Icon(Icons.close_rounded),
      ),
      maxHeightFactor: 0.9,
      footer: Row(
        children: [
          TextButton(
            key: const ValueKey('txn-search-filter-reset'),
            onPressed: _resetDraft,
            child: const Text('重置'),
          ),
          const Spacer(),
          FilledButton(
            key: const ValueKey('txn-search-filter-confirm'),
            onPressed: _amountError == null ? _apply : null,
            child: const Text('确认'),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FilterRow(
            label: '收支类型',
            childBuilder: (context, width) => LedgerMultiSelect<FlowKind>(
              controlKey: const ValueKey('txn-search-filter-flow'),
              menuWidth: width,
              emptyLabel: '全部类型',
              items: const [
                LedgerSelectItem(value: FlowKind.expense, label: '支出'),
                LedgerSelectItem(value: FlowKind.income, label: '收入'),
              ],
              selected: filter.flows,
              onChanged: (next) =>
                  setState(() => _draft = _updated(flows: next)),
            ),
          ),
          _FilterRow(
            label: '时间',
            childBuilder: (context, width) => LedgerSelect<String>(
              controlKey: const ValueKey('txn-search-filter-time'),
              menuWidth: width,
              initialValue: filter.preset.name,
              items: [
                for (final preset in TxnRangePreset.values)
                  LedgerSelectItem(
                    value: preset.name,
                    label: _presetMenuLabel(preset, filter),
                  ),
              ],
              onChanged: _selectTime,
            ),
          ),
          if (filter.preset == TxnRangePreset.custom)
            _FilterRow(
              label: '起止日期',
              childBuilder: (context, width) => Row(
                children: [
                  Expanded(
                    child: _DateField(
                      key: const ValueKey('txn-search-filter-start'),
                      label: '起始日期',
                      value: filter.customRange?.start,
                      onTap: () => _pickDate(isStart: true),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '—',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _DateField(
                      key: const ValueKey('txn-search-filter-end'),
                      label: '截止日期',
                      value: filter.customRange?.end,
                      onTap: () => _pickDate(isStart: false),
                    ),
                  ),
                ],
              ),
            ),
          _FilterRow(
            label: '分类',
            childBuilder: (context, width) => LedgerSelect<String>(
              controlKey: const ValueKey('txn-search-filter-category'),
              menuWidth: width,
              initialValue: filter.categoryId ?? _allId,
              items: [
                const LedgerSelectItem(value: _allId, label: '全部'),
                const LedgerSelectItem(
                  value: TxnFilter.uncategorizedCategoryId,
                  label: '未分类',
                ),
                for (final option in filter.categoryOptions(widget.categories))
                  LedgerSelectItem(value: option.id, label: option.label),
              ],
              onChanged: _selectCategory,
            ),
          ),
          _FilterRow(
            label: '金额',
            childBuilder: (context, width) => Row(
              children: [
                Expanded(
                  child: _AmountField(
                    fieldKey: const ValueKey('txn-search-filter-min'),
                    controller: _minCtrl,
                    hint: '最低金额',
                    onChanged: _onAmountChanged,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '—',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: _AmountField(
                    fieldKey: const ValueKey('txn-search-filter-max'),
                    controller: _maxCtrl,
                    hint: '最高金额',
                    onChanged: _onAmountChanged,
                  ),
                ),
              ],
            ),
          ),
          if (_amountError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                _amountError!,
                key: const ValueKey('txn-search-filter-amount-error'),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
                textAlign: TextAlign.end,
              ),
            ),
          _FilterRow(
            label: '平台',
            childBuilder: (context, width) => LedgerSelect<String>(
              controlKey: const ValueKey('txn-search-filter-platform'),
              menuWidth: width,
              initialValue: filter.platform?.name ?? _allId,
              items: [
                const LedgerSelectItem(value: _allId, label: '全部'),
                for (final platform in _platformOptions)
                  LedgerSelectItem(
                    value: platform.name,
                    label: txnPlatformLabel(platform),
                  ),
              ],
              onChanged: _selectPlatform,
            ),
          ),
          _FilterRow(
            label: '账单来源',
            childBuilder: (context, width) => LedgerMultiSelect<TxnSource>(
              controlKey: const ValueKey('txn-search-filter-source'),
              menuWidth: width,
              emptyLabel: '全部来源',
              items: [
                for (final source in kTxnFilterSourceOrder)
                  LedgerSelectItem(value: source, label: sourceLabel(source)),
              ],
              selected: filter.sources,
              onChanged: (next) =>
                  setState(() => _draft = _updated(sources: next)),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一行筛选维度：左边是维度名，右边是下拉或输入控件。
final class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.label, required this.childBuilder});

  final String label;
  final Widget Function(BuildContext context, double width) childBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 64,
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

final class _DateField extends StatelessWidget {
  const _DateField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final DateTime? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = value;
    final text = date == null ? label : _shortDate(date);
    return Material(
      color: colors.surfaceContainerHigh,
      borderRadius: context.ledgerShapes.circular(999),
      child: InkWell(
        borderRadius: context.ledgerShapes.circular(999),
        onTap: onTap,
        child: SizedBox(
          height: 36,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: date == null
                      ? colors.onSurfaceVariant
                      : colors.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _AmountField extends StatelessWidget {
  const _AmountField({
    required this.fieldKey,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String hint;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = context.ledgerShapes.circular(999);
    return TextField(
      key: fieldKey,
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}\.?\d{0,2}')),
      ],
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: theme.textTheme.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        filled: true,
        fillColor: colors.surfaceContainerHigh,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.primary),
        ),
      ),
      onChanged: (_) => onChanged(),
    );
  }
}