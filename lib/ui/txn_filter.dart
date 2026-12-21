import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../domain/model/category.dart';
import '../domain/model/ledger_view.dart';
import '../domain/rules/report.dart';
import 'widgets/source_badge.dart' show sourceLabel;
import 'widgets/txn_day_section.dart' show txnPlatformLabel;

/// 流水页的时间快捷区间；顶栏筛选弹窗与两套形态共用。
enum TxnRangePreset {
  all,
  thisMonth,
  lastMonth,
  recent90,
  thisYear,
  lastYear,
  custom,
}

/// 流水页的一份筛选条件：时间、平台、类目、收支类型、金额区间与账单来源。
///
/// 明细和汇总只是同一组数据的两种表示，筛选条件由宿主持有一次，
/// 不允许各形态各存一份，否则切换视图时会出现“筛选跟着丢”的问题。
final class TxnFilter {
  const TxnFilter({
    this.preset = TxnRangePreset.all,
    this.customRange,
    this.platform,
    this.categoryId,
    this.query = '',
    this.flows = const {},
    this.minAmountCents,
    this.maxAmountCents,
    this.sources = const {},
  });

  /// 未分类流水在筛选里使用的哨兵 id，避免和真实类目 id 冲突。
  static const uncategorizedCategoryId = '__uncategorized__';

  final TxnRangePreset preset;
  final DateTimeRange? customRange;
  final TxnPlatform? platform;
  final String? categoryId;

  /// 流水搜索词；与筛选一起保存，明细、汇总和批量全选看到的是同一批结果。
  final String query;

  /// 收支类型口径；空集表示不限类型。
  final Set<FlowKind> flows;

  /// 金额区间（分，按绝对值比较）；为空表示该侧不设限。
  final int? minAmountCents;
  final int? maxAmountCents;

  /// 账单来源口径；空集表示不限来源。
  final Set<TxnSource> sources;

  /// 是否设置了金额区间。
  bool get hasAmountRange => minAmountCents != null || maxAmountCents != null;

  /// 除搜索词与时间以外是否还有额外的细筛条件。
  bool get hasDetailConditions =>
      flows.isNotEmpty ||
      hasAmountRange ||
      sources.isNotEmpty ||
      platform != null ||
      categoryId != null;

  /// 时间区间；[TxnRangePreset.all] 返回 null 表示全部时间。
  DateTimeRange? rangeAt(DateTime now) => switch (preset) {
    TxnRangePreset.all => null,
    TxnRangePreset.thisMonth => DateTimeRange(
      start: DateTime(now.year, now.month, 1),
      end: DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999),
    ),
    TxnRangePreset.lastMonth => DateTimeRange(
      start: DateTime(now.year, now.month - 1, 1),
      end: DateTime(now.year, now.month, 0, 23, 59, 59, 999),
    ),
    TxnRangePreset.recent90 => DateTimeRange(
      start: DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(days: 89)),
      end: DateTime(now.year, now.month, now.day, 23, 59, 59, 999),
    ),
    TxnRangePreset.thisYear => DateTimeRange(
      start: DateTime(now.year, 1, 1),
      end: DateTime(now.year, 12, 31, 23, 59, 59, 999),
    ),
    TxnRangePreset.lastYear => DateTimeRange(
      start: DateTime(now.year - 1, 1, 1),
      end: DateTime(now.year - 1, 12, 31, 23, 59, 59, 999),
    ),
    TxnRangePreset.custom => customRange,
  };

  /// 汇总视图使用的报表区间。
  ///
  /// 汇总与明细必须套同一段时间：这里把快捷区间换算成左闭右开的
  /// [ReportPeriod]；趋势的分桶单位按区间长短选择，最长回看 6 期。
  ReportPeriod reportPeriodAt(DateTime now, {DateTime? earliest}) {
    final range = rangeAt(now);
    final DateTime start;
    final DateTime end;
    if (range == null) {
      final first = earliest ?? DateTime(now.year, now.month, 1);
      start = DateTime(first.year, first.month, 1);
      final monthAfterNow = DateTime(now.year, now.month + 1, 1);
      final monthAfterFirst = DateTime(first.year, first.month + 1, 1);
      end = monthAfterFirst.isAfter(monthAfterNow)
          ? monthAfterFirst
          : monthAfterNow;
    } else {
      start = DateTime(range.start.year, range.start.month, range.start.day);
      end = DateTime(
        range.end.year,
        range.end.month,
        range.end.day,
      ).add(const Duration(days: 1));
    }
    final days = end.difference(start).inDays;
    final unit = days <= 14
        ? ReportPeriodUnit.day
        : days <= 60
        ? ReportPeriodUnit.week
        : ReportPeriodUnit.month;
    return ReportPeriod(unit: unit, start: start, end: end);
  }

  /// 趋势图回看期数；日粒度多看一天，其余统一 6 期。
  int trendPointsFor(ReportPeriod period) =>
      period.unit == ReportPeriodUnit.day ? 7 : 6;

  /// 一条流水是否落在当前筛选里。
  ///
  /// [applyCategory] 供收支归类列表使用：那里本来只列未分类流水，
  /// 再套类目筛选只会永远为空，所以只沿用时间与平台。
  bool matches(
    Txn txn,
    CategoryTree categories, {
    DateTime? now,
    bool applyCategory = true,
  }) {
    final range = now == null ? null : rangeAt(now);
    if (range != null &&
        (txn.occurredAt.isBefore(range.start) ||
            txn.occurredAt.isAfter(range.end))) {
      return false;
    }
    final selectedPlatform = platform;
    if (selectedPlatform != null && !txn.platforms.contains(selectedPlatform)) {
      return false;
    }
    if (!_matchesQuery(txn, categories)) return false;
    if (flows.isNotEmpty && !flows.contains(txn.flow)) return false;
    if (hasAmountRange) {
      final cents = txn.amountCents.abs();
      final minCents = minAmountCents;
      final maxCents = maxAmountCents;
      if (minCents != null && cents < minCents) return false;
      if (maxCents != null && cents > maxCents) return false;
    }
    if (sources.isNotEmpty && txn.sources.intersection(sources).isEmpty) {
      return false;
    }
    if (!applyCategory) return true;
    final selectedCategory = categoryId;
    if (selectedCategory == null) return true;
    if (selectedCategory == uncategorizedCategoryId) {
      return txn.categoryId == null &&
          (txn.flow == FlowKind.expense ||
              txn.flow == FlowKind.income ||
              txn.flow == FlowKind.yieldIncome);
    }
    if (txn.categoryId == selectedCategory) return true;
    var node = categories.byId(txn.categoryId);
    final seen = <String>{};
    while (node != null) {
      if (node.parentId == selectedCategory) return true;
      final parentId = node.parentId;
      if (parentId == null || !seen.add(node.id)) break;
      node = categories.byId(parentId);
    }
    return false;
  }

  bool _matchesQuery(Txn txn, CategoryTree categories) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    final amount = (txn.amountCents.abs() / 100).toStringAsFixed(2);
    final category =
        categories.pathOf(txn.categoryId) ?? txn.categoryPath ?? '';
    final haystack = <String>[
      txn.title,
      txn.counterparty,
      txn.description,
      txn.displayTitle,
      category,
      amount,
      '${txn.occurredAt.year}-${txn.occurredAt.month.toString().padLeft(2, '0')}-${txn.occurredAt.day.toString().padLeft(2, '0')}',
    ].join(' ').toLowerCase();
    return normalized
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .every(haystack.contains);
  }

  /// 时间口径的展示文案。
  String rangeLabel(DateTime now) {
    final range = rangeAt(now);
    if (range == null) return '全部时间';
    return '${_shortDate(range.start)} 至 ${_shortDate(range.end)}';
  }

  /// 平台口径的展示文案。
  String get platformLabel =>
      platform == null ? '全部平台' : txnPlatformLabel(platform!);

  /// 类目口径的展示文案。
  String categoryLabel(CategoryTree categories) {
    final id = categoryId;
    if (id == null) return '全部类目';
    if (id == uncategorizedCategoryId) return '未分类';
    final path = categories.pathOf(id);
    return path == null ? '未分类' : path.replaceAll(' / ', '·');
  }

  /// 收支类型口径的展示文案；未选时为 null。
  String? get flowFilterLabel {
    if (flows.isEmpty) return null;
    final labels = [
      for (final kind in FlowKind.values)
        if (flows.contains(kind)) txnFlowKindLabel(kind),
    ];
    return labels.isEmpty ? null : labels.join('/');
  }

  /// 金额区间口径的展示文案；未设置时为 null。
  String? get amountFilterLabel {
    final minCents = minAmountCents;
    final maxCents = maxAmountCents;
    if (minCents == null && maxCents == null) return null;
    String yuan(int cents) {
      final text = (cents / 100).toStringAsFixed(2);
      return text.replaceFirst(RegExp(r'\.00$'), '');
    }

    if (minCents != null && maxCents != null) {
      return '¥${yuan(minCents)}-¥${yuan(maxCents)}';
    }
    if (minCents != null) return '≥ ¥${yuan(minCents)}';
    return '≤ ¥${yuan(maxCents!)}';
  }

  /// 账单来源口径的展示文案；未选时为 null。
  String? get sourcesFilterLabel {
    if (sources.isEmpty) return null;
    final labels = [
      for (final source in kTxnFilterSourceOrder)
        if (sources.contains(source)) sourceLabel(source),
    ];
    return labels.isEmpty ? null : labels.join('/');
  }

  /// 类目筛选里展示的选项；父类目在前，子类目用「父·子」路径。
  List<TxnFilterCategoryOption> categoryOptions(CategoryTree categories) {
    final options = <TxnFilterCategoryOption>[];
    for (final kind in CategoryKind.values) {
      final prefix = kind == CategoryKind.income ? '收入·' : '';
      for (final root in categories.rootsOf(kind)) {
        options.add(TxnFilterCategoryOption(root.id, '$prefix${root.name}'));
        for (final child in categories.childrenOf(root.id)) {
          options.add(
            TxnFilterCategoryOption(
              child.id,
              '$prefix${root.name}·${child.name}',
            ),
          );
        }
      }
    }
    return options;
  }

  static String _shortDate(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }

  @override
  bool operator ==(Object other) =>
      other is TxnFilter &&
      other.preset == preset &&
      other.customRange == customRange &&
      other.platform == platform &&
      other.categoryId == categoryId &&
      other.query == query &&
      setEquals(other.flows, flows) &&
      other.minAmountCents == minAmountCents &&
      other.maxAmountCents == maxAmountCents &&
      setEquals(other.sources, sources);

  @override
  int get hashCode => Object.hash(
    preset,
    customRange,
    platform,
    categoryId,
    query,
    Object.hashAllUnordered(flows),
    minAmountCents,
    maxAmountCents,
    Object.hashAllUnordered(sources),
  );
}

/// 账单来源筛选里选项的展示顺序：自动记账在前，手动记账在最后。
const kTxnFilterSourceOrder = <TxnSource>[
  TxnSource.page,
  TxnSource.notify,
  TxnSource.sms,
  TxnSource.csv,
  TxnSource.pouch,
  TxnSource.marketplace,
  TxnSource.manual,
];

/// 收支类型筛选用的文案。
String txnFlowKindLabel(FlowKind flow) => switch (flow) {
  FlowKind.expense => '支出',
  FlowKind.income => '收入',
  FlowKind.transfer => '资金转移',
  FlowKind.investmentIn => '投资转入',
  FlowKind.investmentOut => '投资转出',
  FlowKind.yieldIncome => '收益',
  FlowKind.adjustment => '调整',
  FlowKind.excluded => '不计入',
};

/// 流水页筛选条件的唯一状态源。
///
/// 顶栏的玻璃筛选弹窗、明细列表和汇总报表都监听这一份状态，避免切换
/// 形态或收起弹窗后各自保留一份筛选条件。
final class TxnFilterController extends ChangeNotifier {
  TxnFilterController({TxnFilter initialFilter = const TxnFilter()})
    : _filter = initialFilter;

  TxnFilter _filter;

  TxnFilter get filter => _filter;

  /// 当前生效的筛选维度数，用于顶栏筛选按钮上的角标。
  int get activeCount =>
      (filter.preset == TxnRangePreset.all ? 0 : 1) +
      (filter.platform == null ? 0 : 1) +
      (filter.categoryId == null ? 0 : 1) +
      (filter.query.trim().isEmpty ? 0 : 1) +
      (filter.flows.isEmpty ? 0 : 1) +
      (filter.hasAmountRange ? 1 : 0) +
      (filter.sources.isEmpty ? 0 : 1);

  bool get hasActiveFilter => activeCount > 0;

  static const _keep = Object();

  TxnFilter _next({
    Object? preset = _keep,
    Object? customRange = _keep,
    Object? platform = _keep,
    Object? categoryId = _keep,
    Object? query = _keep,
    Object? flows = _keep,
    Object? minAmountCents = _keep,
    Object? maxAmountCents = _keep,
    Object? sources = _keep,
  }) {
    final f = _filter;
    return TxnFilter(
      preset: identical(preset, _keep) ? f.preset : preset as TxnRangePreset,
      customRange: identical(customRange, _keep)
          ? f.customRange
          : customRange as DateTimeRange?,
      platform: identical(platform, _keep)
          ? f.platform
          : platform as TxnPlatform?,
      categoryId: identical(categoryId, _keep)
          ? f.categoryId
          : categoryId as String?,
      query: identical(query, _keep) ? f.query : query as String,
      flows: identical(flows, _keep) ? f.flows : flows as Set<FlowKind>,
      minAmountCents: identical(minAmountCents, _keep)
          ? f.minAmountCents
          : minAmountCents as int?,
      maxAmountCents: identical(maxAmountCents, _keep)
          ? f.maxAmountCents
          : maxAmountCents as int?,
      sources: identical(sources, _keep)
          ? f.sources
          : sources as Set<TxnSource>,
    );
  }

  void setPreset(TxnRangePreset preset) {
    if (preset == TxnRangePreset.custom) return;
    _replace(_next(preset: preset));
  }

  void setCustomRange(DateTimeRange range) {
    _replace(_next(preset: TxnRangePreset.custom, customRange: range));
  }

  void setPlatform(TxnPlatform? platform) {
    _replace(_next(platform: platform));
  }

  void setCategoryId(String? categoryId) {
    _replace(_next(categoryId: categoryId));
  }

  void setQuery(String query) {
    _replace(_next(query: query));
  }

  void setFlows(Set<FlowKind> flows) {
    _replace(_next(flows: Set<FlowKind>.unmodifiable(flows)));
  }

  void setAmountRange({int? minCents, int? maxCents}) {
    _replace(_next(minAmountCents: minCents, maxAmountCents: maxCents));
  }

  void setSources(Set<TxnSource> sources) {
    _replace(_next(sources: Set<TxnSource>.unmodifiable(sources)));
  }

  void reset() => _replace(const TxnFilter());

  void replace(TxnFilter filter) => _replace(filter);

  void _replace(TxnFilter next) {
    if (next == _filter) return;
    _filter = next;
    notifyListeners();
  }
}

/// 类目筛选的单个选项。
final class TxnFilterCategoryOption {
  const TxnFilterCategoryOption(this.id, this.label);

  final String id;
  final String label;
}

/// 把当前筛选条件挂到流水页子树，供明细列表与汇总报表读取。
///
/// 条件只由宿主 [TxnFilterController] 修改；这里不重复暴露写入口。
final class TxnFilterScope extends InheritedWidget {
  const TxnFilterScope({
    super.key,
    required this.filter,
    required this.now,
    required this.categories,
    required super.child,
  });

  final TxnFilter filter;
  final DateTime now;
  final CategoryTree categories;

  static TxnFilterScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TxnFilterScope>();

  @override
  bool updateShouldNotify(TxnFilterScope oldWidget) =>
      filter != oldWidget.filter ||
      now != oldWidget.now ||
      categories != oldWidget.categories;
}
