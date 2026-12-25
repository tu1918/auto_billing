import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/edit_txn.dart';
import '../../core/money.dart';
import '../../domain/category_usage.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/rules/report.dart';
import '../../domain/theme/theme_tokens.dart';
import '../account_tracking_scope.dart';
import '../advance_labels.dart';
import '../txn_filter.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_selection_page.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/report_charts.dart';

/// 报表页展示哪些区块；由顶栏「更多操作 → 展示内容」切换。
final class ReportSections {
  const ReportSections({
    this.trend = false,
    this.categoryPie = true,
    this.accountPie = true,
  });

  /// 趋势折线图：默认不占首屏，需要时从更多菜单打开。
  final bool trend;
  final bool categoryPie;
  final bool accountPie;

  ReportSections copyWith({bool? trend, bool? categoryPie, bool? accountPie}) =>
      ReportSections(
        trend: trend ?? this.trend,
        categoryPie: categoryPie ?? this.categoryPie,
        accountPie: accountPie ?? this.accountPie,
      );

  @override
  bool operator ==(Object other) =>
      other is ReportSections &&
      other.trend == trend &&
      other.categoryPie == categoryPie &&
      other.accountPie == accountPie;

  @override
  int get hashCode => Object.hash(trend, categoryPie, accountPie);
}

/// 报表页：统计图表与收支归类共用一页。
final class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.session,
    this.editTxn,
    this.batchMode = false,
    this.contentTopInset = 0,
    this.sections = const ReportSections(),
  });

  final LedgerSession session;
  final EditTxnUseCase? editTxn;

  /// 首页工具栏启动的批量模式；报表页只进入收支类型归类。
  final bool batchMode;

  /// 顶栏改为透明浮层后，内容需要额外让出的高度。
  final double contentTopInset;

  /// 由宿主报表页顶栏的「展示内容」菜单决定展示哪些区块。
  final ReportSections sections;

  @override
  State<ReportPage> createState() => ReportViewState();
}

enum _ReportSection { summary, classify }

class ReportViewState extends State<ReportPage> {
  _ReportSection _section = _ReportSection.summary;
  bool _batchBusy = false;

  int? _selectedCategory;
  int? _selectedAccount;

  /// 类目饼图口径：默认支出 + 大类，可在饼图右上角切换。
  bool _categoryIncome = false;
  bool _categoryDetailed = false;
  CategoryKind _classifyKind = CategoryKind.expense;
  final Set<String> _classifySelected = {};

  @override
  void initState() {
    super.initState();
    if (widget.batchMode) _section = _ReportSection.classify;
  }

  TxnFilter? _lastFilter;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final filter = TxnFilterScope.maybeOf(context)?.filter;
    if (filter != _lastFilter) {
      _lastFilter = filter;
      // 筛选条件变了，饼图选中项可能指向已经不存在的扇区。
      _selectedCategory = null;
      _selectedAccount = null;
    }
  }

  @override
  void didUpdateWidget(covariant ReportPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.batchMode && !oldWidget.batchMode) {
      _section = _ReportSection.classify;
    } else if (!widget.batchMode && oldWidget.batchMode) {
      // 批量模式即使从明细页启动，隐藏的汇总视图也会收到 batchMode。
      // 退出时恢复报表，避免下次切到汇总仍停在旧归类态。
      _section = _ReportSection.summary;
    }
  }

  LedgerView get _view => widget.session.view;

  DateTime get _now => widget.session.now;

  String _accountName(String accountId) {
    for (final account in _view.accounts) {
      if (account.id == accountId) return account.displayName;
    }
    return accountId.replaceFirst('acct:', '');
  }

  void _setSection(_ReportSection section) {
    setState(() => _section = section);
  }

  /// 全部时间口径从账本最早一笔开始，避免趋势图全是空月份。
  DateTime? get _earliestTxn {
    DateTime? earliest;
    for (final txn in _view.txnsOf()) {
      if (earliest == null || txn.occurredAt.isBefore(earliest)) {
        earliest = txn.occurredAt;
      }
    }
    return earliest;
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    return Padding(
      padding: EdgeInsets.only(top: widget.contentTopInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionBar(section: _section, onChanged: _setSection),
          Expanded(
            child: IndexedStack(
              index: _section.index,
              children: [
                _buildSummary(context, view),
                _buildClassify(context, view),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 报表

  Widget _buildSummary(BuildContext context, LedgerView view) {
    final scope = TxnFilterScope.maybeOf(context);
    final filter = scope?.filter ?? const TxnFilter();
    final now = scope?.now ?? _now;
    // 汇总与明细共用顶栏玻璃弹窗里的筛选条件；报表单位固定为月，
    // 不再自带日 / 周 / 月 / 季 / 年切换，也不在内容区重复放筛选入口。
    final accountTrackingEnabled = AccountTrackingScope.enabledOf(
      context,
      fallback: widget.session.config.accountTrackingEnabled,
    );
    final period = filter.reportPeriodAt(now, earliest: _earliestTxn);
    bool includes(Txn txn) => filter.matches(txn, view.categories, now: now);
    final report = buildLedgerReport(
      view,
      period,
      trendPoints: filter.trendPointsFor(period),
      include: includes,
    );
    final theme = Theme.of(context);
    final sections = widget.sections;
    final categoryShares = _categoryPieShares(view, report);
    final selectedShare =
        _selectedCategory != null && _selectedCategory! < categoryShares.length
        ? categoryShares[_selectedCategory!]
        : null;
    final rankEntries = _rankEntries(
      view,
      period,
      includes,
      selectedShare: selectedShare,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        LedgerGlassCard(
          kind: ThemeComponentKind.reportCard,
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _SummaryMetric(
                        label: '净收支',
                        cents: report.balanceCents,
                        color: report.balanceCents >= 0
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.error,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SummaryMetric(
                        label: '收入',
                        cents: report.incomeCents,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SummaryMetric(
                        label: '支出',
                        cents: report.expenseCents,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${_periodLabel(report.period)} · 计入 ${report.txnCount} 笔 · '
                    '理财收益 ¥ ${Money(report.yieldCents)}'
                    '\n资金转移与不计收支不计入合计',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (sections.trend) ...[
          const SizedBox(height: 20),
          _ReportSectionTitle(
            title: '趋势',
            subtitle: '最近 ${report.trend.length} 个月',
          ),
          const SizedBox(height: 8),
          LedgerGlassCard(
            kind: ThemeComponentKind.reportCard,
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Column(
                children: [
                  ReportTrendLineChart(
                    key: const ValueKey('report-trend-line-chart'),
                    points: report.trend,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      _TrendLegendDot(
                        label: '收入',
                        cents: report.trend.lastOrNull?.incomeCents ?? 0,
                        color: theme.colorScheme.primary,
                      ),
                      _TrendLegendDot(
                        label: '支出',
                        cents: report.trend.lastOrNull?.expenseCents ?? 0,
                        color: theme.colorScheme.error,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        if (sections.categoryPie) ...[
          const SizedBox(height: 20),
          _ReportSectionTitle(
            title: '类目占比',
            subtitle:
                '${_categoryIncome ? '收入' : '支出'} ¥ '
                '${Money(_categoryIncome ? report.incomeCents : report.expenseCents)}',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ToggleGroup(
                  keyPrefix: 'report-category-kind',
                  options: [
                    _ToggleOption(
                      key: 'expense',
                      label: '支出',
                      selected: !_categoryIncome,
                    ),
                    _ToggleOption(
                      key: 'income',
                      label: '收入',
                      selected: _categoryIncome,
                    ),
                  ],
                  onChanged: (key) => setState(() {
                    _categoryIncome = key == 'income';
                    _selectedCategory = null;
                  }),
                ),
                const SizedBox(width: 6),
                _ToggleGroup(
                  keyPrefix: 'report-category-granularity',
                  options: [
                    _ToggleOption(
                      key: 'group',
                      label: '大类',
                      selected: !_categoryDetailed,
                    ),
                    _ToggleOption(
                      key: 'detail',
                      label: '详细',
                      selected: _categoryDetailed,
                    ),
                  ],
                  onChanged: (key) => setState(() {
                    _categoryDetailed = key == 'detail';
                    _selectedCategory = null;
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _PieReportCard(
            empty: _categoryIncome ? '这个周期没有收入' : '这个周期没有支出',
            child: categoryShares.isEmpty
                ? null
                : ReportPieChart(
                    key: const ValueKey('report-category-pie-chart'),
                    keyPrefix: 'report-category',
                    data: [
                      for (final item in categoryShares)
                        ReportPieDatum(label: item.label, cents: item.cents),
                    ],
                    selectedIndex: _selectedCategory,
                    onSelected: (index) => setState(
                      () => _selectedCategory = _selectedCategory == index
                          ? null
                          : index,
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          _ReportRankCard(
            title: selectedShare == null
                ? '全部${_categoryIncome ? '收入' : '支出'}排行'
                : '${selectedShare.label} · 排行',
            totalCount: rankEntries.length,
            entries: rankEntries,
            showCategory: selectedShare == null,
          ),
        ],
        if (accountTrackingEnabled && sections.accountPie) ...[
          const SizedBox(height: 20),
          const _ReportSectionTitle(title: '账户占比'),
          const SizedBox(height: 8),
          _PieReportCard(
            empty: '这个周期没有支出',
            child: report.accountShares.isEmpty
                ? null
                : ReportPieChart(
                    key: const ValueKey('report-account-pie-chart'),
                    keyPrefix: 'report-account',
                    data: [
                      for (final item in report.accountShares)
                        ReportPieDatum(label: item.name, cents: item.cents),
                    ],
                    selectedIndex: _selectedAccount,
                    onSelected: (index) => setState(
                      () => _selectedAccount = _selectedAccount == index
                          ? null
                          : index,
                    ),
                  ),
          ),
        ],
      ],
    );
  }

  /// 饼图数据：收入 / 支出 × 大类 / 详细，统一按金额从高到低排序。
  List<ReportCategoryShare> _categoryPieShares(
    LedgerView view,
    LedgerReport report,
  ) {
    final source = _categoryIncome
        ? report.incomeCategoryShares
        : report.categoryShares;
    if (_categoryDetailed) {
      return [...source]..sort((a, b) => b.cents.compareTo(a.cents));
    }
    final totals = <String?, int>{};
    final labels = <String?, String>{};
    for (final share in source) {
      final key = _categoryGroupKey(view.categories, share.categoryId);
      totals.update(
        key,
        (value) => value + share.cents,
        ifAbsent: () => share.cents,
      );
      labels[key] = key == null
          ? '未分类'
          : (view.categories.byId(key)?.name ?? share.label);
    }
    return [
      for (final entry in totals.entries)
        ReportCategoryShare(
          categoryId: entry.key,
          label: labels[entry.key] ?? '未分类',
          cents: entry.value,
        ),
    ]..sort((a, b) => b.cents.compareTo(a.cents));
  }

  /// 大类归并到根类目；详细保留流水自己的类目 id。
  String? _categoryGroupKey(CategoryTree categories, String? categoryId) {
    if (categoryId == null) return null;
    if (_categoryDetailed) return categoryId;
    var node = categories.byId(categoryId);
    final seen = <String>{};
    while (node != null && node.parentId != null) {
      if (!seen.add(node.id)) break;
      final parent = categories.byId(node.parentId);
      if (parent == null) break;
      node = parent;
    }
    return node?.id ?? categoryId;
  }

  /// 金额排行：选中类目时只看该类目，收起时看范围内全部流水。
  List<_RankEntry> _rankEntries(
    LedgerView view,
    ReportPeriod period,
    bool Function(Txn txn) includes, {
    required ReportCategoryShare? selectedShare,
  }) {
    final entries = <_RankEntry>[];
    for (final txn in view.txnsOf()) {
      if (!period.contains(txn.occurredAt) || !includes(txn)) continue;
      final cents = _categoryIncome
          ? txn.effects.incomeUnder(StatsBasis.economic)
          : txn.effects.expenseUnder(StatsBasis.economic);
      if (cents <= 0) continue;
      if (selectedShare != null &&
          _categoryGroupKey(view.categories, txn.categoryId) !=
              selectedShare.categoryId) {
        continue;
      }
      entries.add(
        _RankEntry(
          id: txn.id,
          title: txn.displayTitle,
          date: txn.occurredAt,
          categoryLabel: view.categories.pathOf(txn.categoryId) ?? '未分类',
          cents: cents,
        ),
      );
    }
    entries.sort((a, b) {
      final byCents = b.cents.compareTo(a.cents);
      return byCents != 0 ? byCents : b.date.compareTo(a.date);
    });
    return entries;
  }

  // ------------------------------------------------------------ 收支类型

  Widget _buildClassify(BuildContext context, LedgerView view) {
    final theme = Theme.of(context);
    // 归类列表只列未分类流水，类目筛选对它没有意义；时间与平台沿用顶栏弹窗。
    final scope = TxnFilterScope.maybeOf(context);
    final filter = scope?.filter ?? const TxnFilter();
    final now = scope?.now ?? _now;
    final accountTrackingEnabled = AccountTrackingScope.enabledOf(
      context,
      fallback: widget.session.config.accountTrackingEnabled,
    );
    final candidates = [
      for (final txn in view.txnsOf())
        if (txn.categoryId == null &&
            txn.isEffective &&
            _matchesKind(txn, _classifyKind) &&
            filter.matches(
              txn,
              view.categories,
              now: now,
              applyCategory: false,
            ))
          txn,
    ]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final selectedLive = {
      for (final txn in candidates)
        if (_classifySelected.contains(txn.id)) txn.id,
    };
    final selected = selectedLive.length;
    final haveEdit = widget.editTxn != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
          child: Row(
            children: [
              for (final kind in CategoryKind.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(categoryKindLabel(kind)),
                    selected: _classifyKind == kind,
                    onSelected: (_) => setState(() {
                      _classifyKind = kind;
                      _classifySelected.clear();
                    }),
                  ),
                ),
              const Spacer(),
              TextButton(
                key: const ValueKey('report-classify-all'),
                onPressed: candidates.isEmpty
                    ? null
                    : () => setState(() {
                        if (selectedLive.length == candidates.length) {
                          _classifySelected.clear();
                        } else {
                          _classifySelected
                            ..clear()
                            ..addAll(candidates.map((txn) => txn.id));
                        }
                      }),
                child: Text(
                  selectedLive.length == candidates.length ? '取消全选' : '全选',
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(
            '${categoryKindLabel(_classifyKind)} · ${candidates.length} 笔未分类',
            style: theme.textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: candidates.isEmpty
              ? const _ReportEmpty(title: '没有待归类的流水', message: '这一侧的流水都已经有类目。')
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
                  itemCount: candidates.length,
                  itemBuilder: (context, index) {
                    final txn = candidates[index];
                    return CheckboxListTile(
                      key: ValueKey('report-classify-${txn.id}'),
                      value: _classifySelected.contains(txn.id),
                      dense: true,
                      onChanged: haveEdit
                          ? (value) => setState(() {
                              if (value ?? false) {
                                _classifySelected.add(txn.id);
                              } else {
                                _classifySelected.remove(txn.id);
                              }
                            })
                          : null,
                      secondary: SizedBox(
                        width: 120,
                        child: InkWell(
                          key: ValueKey('report-classify-pick-${txn.id}'),
                          onTap: haveEdit && !_batchBusy
                              ? () => unawaited(_pickCategory(txn))
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Builder(
                                    builder: (context) {
                                      final pickable = _view.categories
                                          .isSelectable(txn.categoryId);
                                      final label =
                                          _view.categories.pathOf(
                                            txn.categoryId,
                                          ) ??
                                          '未分类';
                                      return Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              color: pickable
                                                  ? null
                                                  : Theme.of(context)
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                            ),
                                      );
                                    },
                                  ),
                                ),
                                const Icon(Icons.chevron_right, size: 16),
                              ],
                            ),
                          ),
                        ),
                      ),
                      title: Text(
                        txn.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          _shortDate(txn.occurredAt),
                          '¥ ${Money(txn.amountCents)}',
                          if (accountTrackingEnabled)
                            _accountName(txn.accountId ?? ''),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  },
                ),
        ),
        if (selected > 0 && haveEdit)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Text('已选 $selected 笔'),
                  const Spacer(),
                  FilledButton(
                    key: const ValueKey('report-classify-apply'),
                    onPressed: _applyCategory,
                    child: const Text('归类'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  bool _matchesKind(Txn txn, CategoryKind kind) => switch (kind) {
    CategoryKind.expense => txn.flow == FlowKind.expense,
    CategoryKind.income =>
      txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome,
  };

  /// 单行归类进入独立选择页（规范 §7）：选择即保存并自动返回。
  Future<void> _pickCategory(Txn txn) async {
    final categories = _view.categories;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LedgerSelectionPage<String>(
          title: '设置类目',
          currentValue: categories.isSelectable(txn.categoryId)
              ? txn.categoryId
              : null,
          onSelected: (value) => _setRowCategory(txn, value),
          options: [
            for (final category in categories.selectableOf(_classifyKind))
              LedgerSelectionOption(
                value: category.id,
                label: categories.pathOf(category.id) ?? category.name,
              ),
          ],
        ),
      ),
    );
  }

  Future<bool> _setRowCategory(Txn txn, String categoryId) async {
    final edit = widget.editTxn;
    if (edit == null || _batchBusy) return false;
    setState(() => _batchBusy = true);
    try {
      await edit(txnId: txn.id, categoryId: categoryId);
      if (mounted) setState(() => _classifySelected.remove(txn.id));
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('归类失败：$error')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _applyCategory() async {
    final edit = widget.editTxn;
    if (edit == null) return;
    final choice = await showCategoryPicker(
      context,
      tree: _view.categories,
      kind: _classifyKind,
      frequentCategoryIds: frequentCategoryIdsOf(_view, kind: _classifyKind),
    );
    if (choice == null || !mounted) return;
    final categoryId = choice.clear ? null : choice.id;
    if (categoryId == null) return;
    final ids = {..._classifySelected};
    var done = 0;
    for (final id in ids) {
      try {
        await edit(txnId: id, categoryId: categoryId);
        done++;
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('归类失败：$error')));
        }
        break;
      }
    }
    if (!mounted) return;
    setState(_classifySelected.clear);
    if (done > 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已归类 $done 笔')));
    }
  }
}

// ------------------------------------------------------------------ 小组件

class _SectionBar extends StatelessWidget {
  const _SectionBar({required this.section, required this.onChanged});

  final _ReportSection section;
  final ValueChanged<_ReportSection> onChanged;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Row(
        children: [
          for (final item in _ReportSection.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: ValueKey('report-section-${item.name}'),
                label: Text(_sectionLabel(item)),
                selected: section == item,
                showCheckmark: false,
                onSelected: (_) => onChanged(item),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReportSectionTitle extends StatelessWidget {
  const _ReportSectionTitle({
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

/// 饼图右上角的一枚分段切换（例如 支出/收入、大类/详细）。
final class _ToggleOption {
  const _ToggleOption({
    required this.key,
    required this.label,
    required this.selected,
  });

  final String key;
  final String label;
  final bool selected;
}

class _ToggleGroup extends StatelessWidget {
  const _ToggleGroup({
    required this.keyPrefix,
    required this.options,
    required this.onChanged,
  });

  final String keyPrefix;
  final List<_ToggleOption> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: ShapeDecoration(
        color: colors.surfaceContainerHigh,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            Semantics(
              button: true,
              selected: option.selected,
              label: option.label,
              child: Material(
                color: option.selected
                    ? colors.primary.withValues(alpha: 0.18)
                    : Colors.transparent,
                shape: const StadiumBorder(),
                child: InkWell(
                  key: ValueKey('$keyPrefix-${option.key}'),
                  customBorder: const StadiumBorder(),
                  onTap: () => onChanged(option.key),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          option.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: option.selected
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            fontWeight: option.selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

final class _RankEntry {
  const _RankEntry({
    required this.id,
    required this.title,
    required this.date,
    required this.categoryLabel,
    required this.cents,
  });

  final String id;
  final String title;
  final DateTime date;
  final String categoryLabel;
  final int cents;
}

/// 类目详情的金额排行：选中类目时是该类目下的流水，收起时是范围内全部流水。
class _ReportRankCard extends StatelessWidget {
  const _ReportRankCard({
    required this.title,
    required this.totalCount,
    required this.entries,
    required this.showCategory,
  });

  /// 单页最多渲染的行数，避免全部时间 + 大量流水时一次建出上千行。
  static const int maxRows = 50;

  final String title;
  final int totalCount;
  final List<_RankEntry> entries;
  final bool showCategory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visible = entries.take(maxRows).toList();
    final truncated = totalCount > visible.length;
    final header = Row(
      children: [
        Expanded(
          child: Text(
            title,
            key: const ValueKey('report-rank-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          truncated
              ? '共 $totalCount 笔 · 前 ${visible.length} 笔'
              : '$totalCount 笔',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
    if (visible.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
            child: header,
          ),
          const SizedBox(height: 2),
          const LedgerEmptyHint('范围内没有可排行的流水'),
        ],
      );
    }
    return LedgerGlassCard(
      kind: ThemeComponentKind.reportCard,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 6),
            for (var index = 0; index < visible.length; index++)
              Padding(
                key: ValueKey('report-rank-row-$index'),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${index + 1}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            visible[index].title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              _shortDate(visible[index].date),
                              if (showCategory) visible[index].categoryLabel,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '¥ ${Money(visible[index].cents)}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.cents,
    required this.color,
  });

  final String label;
  final int cents;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        // 长数值在窄屏下缩放显示，而不是被省略号截断。
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '¥ ${Money(cents)}',
            maxLines: 1,
            style: theme.textTheme.titleMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _TrendLegendDot extends StatelessWidget {
  const _TrendLegendDot({
    required this.label,
    required this.cents,
    required this.color,
  });

  final String label;
  final int cents;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          '$label ¥ ${Money(cents)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _PieReportCard extends StatelessWidget {
  const _PieReportCard({required this.empty, required this.child});

  final String empty;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      kind: ThemeComponentKind.reportCard,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: child ?? Text(empty, style: theme.textTheme.bodySmall),
      ),
    );
  }
}

class _ReportEmpty extends StatelessWidget {
  const _ReportEmpty({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.insights_outlined,
              size: 42,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 文案

String _sectionLabel(_ReportSection section) => switch (section) {
  _ReportSection.summary => '报表',
  _ReportSection.classify => '收支类型',
};

String _shortDate(DateTime at) =>
    '${at.year}-${_two(at.month)}-${_two(at.day)}';

String _two(int value) => value.toString().padLeft(2, '0');

/// 报表周期的展示文案；报表单位固定为月，整月区间写成「2026年11月」，
/// 没有对齐整月的筛选区间仍按具体日期写清楚。
String _periodLabel(ReportPeriod period) {
  final start = period.start;
  final end = period.end;
  final lastDay = end.subtract(const Duration(days: 1));
  final wholeMonths =
      start.day == 1 &&
      end.day == 1 &&
      end.hour == 0 &&
      end.minute == 0 &&
      end.second == 0 &&
      end.millisecond == 0 &&
      end.microsecond == 0;
  if (wholeMonths) {
    if (start.year == lastDay.year && start.month == lastDay.month) {
      return '${start.year}年${start.month}月';
    }
    return '${start.year}年${start.month}月 - ${lastDay.year}年${lastDay.month}月';
  }
  return '${start.year}-${_two(start.month)}-${_two(start.day)} 至 '
      '${lastDay.year}-${_two(lastDay.month)}-${_two(lastDay.day)}';
}
