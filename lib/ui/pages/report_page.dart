import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/edit_txn.dart';
import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/rules/report.dart';
import '../../domain/theme/theme_tokens.dart';
import '../account_tracking_scope.dart';
import '../advance_labels.dart';
import '../txn_filter.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_selection_page.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/report_charts.dart';

/// 报表页：统计图表与收支归类共用一页。
final class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.session,
    this.editTxn,
    this.batchMode = false,
    this.contentTopInset = 0,
  });

  final LedgerSession session;
  final EditTxnUseCase? editTxn;

  /// 首页工具栏启动的批量模式；报表页只进入收支类型归类。
  final bool batchMode;

  /// 顶栏改为透明浮层后，内容需要额外让出的高度。
  final double contentTopInset;

  @override
  State<ReportPage> createState() => ReportViewState();
}

enum _ReportSection { summary, classify }

class ReportViewState extends State<ReportPage> {
  _ReportSection _section = _ReportSection.summary;
  bool _batchBusy = false;

  int? _selectedCategory;
  int? _selectedAccount;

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
    // 汇总与明细共用顶栏玻璃弹窗里的筛选条件；报表不再自带日 / 周 / 月 /
    // 季 / 年切换，也不在内容区重复放筛选入口。
    final accountTrackingEnabled = AccountTrackingScope.enabledOf(
      context,
      fallback: widget.session.config.accountTrackingEnabled,
    );
    final period = filter.reportPeriodAt(now, earliest: _earliestTxn);
    final report = buildLedgerReport(
      view,
      period,
      trendPoints: filter.trendPointsFor(period),
      include: (txn) => filter.matches(txn, view.categories, now: now),
    );
    final theme = Theme.of(context);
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
                    '计入 ${report.txnCount} 笔 · 理财收益 ¥ ${Money(report.yieldCents)}'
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
        const SizedBox(height: 20),
        _ReportSectionTitle(
          title: '趋势',
          subtitle: '最近 ${report.trend.length} 期',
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
        const SizedBox(height: 20),
        _ReportSectionTitle(
          title: '类目占比',
          subtitle: '支出 ¥ ${Money(report.expenseCents)}',
        ),
        const SizedBox(height: 8),
        _PieReportCard(
          empty: '这个周期没有支出',
          child: report.categoryShares.isEmpty
              ? null
              : ReportPieChart(
                  key: const ValueKey('report-category-pie-chart'),
                  keyPrefix: 'report-category',
                  data: [
                    for (final item in report.categoryShares)
                      ReportPieDatum(label: item.label, cents: item.cents),
                  ],
                  selectedIndex: _selectedCategory,
                  onSelected: (index) =>
                      setState(() => _selectedCategory = index),
                ),
        ),
        if (accountTrackingEnabled) ...[
          const SizedBox(height: 20),
          const _ReportSectionTitle(title: '账户占比', subtitle: '资金去向'),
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
                    onSelected: (index) =>
                        setState(() => _selectedAccount = index),
                  ),
          ),
        ],
      ],
    );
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
  const _ReportSectionTitle({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        if (subtitle != null) ...[
          const SizedBox(width: 8),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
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
