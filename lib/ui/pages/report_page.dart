import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/advance_match.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/edit_txn.dart';
import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/rules/advance_match.dart';
import '../../domain/rules/report.dart';
import '../../domain/theme/theme_tokens.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_selection_page.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/report_charts.dart';

/// 报表页：统计图表、收支归类与垫付收回共用一页。
final class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.session,
    this.editTxn,
    this.batchMode = false,
  });

  final LedgerSession session;
  final EditTxnUseCase? editTxn;

  /// 首页工具栏启动的批量模式；报表页只进入收支类型归类。
  final bool batchMode;

  @override
  State<ReportPage> createState() => ReportViewState();
}

enum _ReportSection { summary, classify, advances }

class ReportViewState extends State<ReportPage> {
  _ReportSection _section = _ReportSection.summary;
  bool _batchBusy = false;

  ReportPeriodUnit _unit = ReportPeriodUnit.month;
  late ReportPeriod _period = ReportPeriod.covering(widget.session.now, _unit);
  int? _selectedCategory;
  int? _selectedAccount;

  CategoryKind _classifyKind = CategoryKind.expense;
  final Set<String> _classifySelected = {};

  @override
  void initState() {
    super.initState();
    if (widget.batchMode) _section = _ReportSection.classify;
  }

  @override
  void didUpdateWidget(covariant ReportPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.batchMode && !oldWidget.batchMode) {
      _section = _ReportSection.classify;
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

  /// 顶栏直接切换周 / 月 / 年报表周期。
  void cyclePeriodUnit() {
    final next = ReportPeriodUnit
        .values[(_unit.index + 1) % ReportPeriodUnit.values.length];
    setState(() {
      _unit = next;
      _period = ReportPeriod.covering(_now, next);
      _selectedCategory = null;
      _selectedAccount = null;
    });
  }

  /// 顶栏直接移动上一期 / 下一期。
  void shiftPeriod(int steps) {
    setState(() {
      _period = _period.shifted(steps);
      _selectedCategory = null;
      _selectedAccount = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionBar(section: _section, onChanged: _setSection),
        Expanded(
          child: IndexedStack(
            index: _section.index,
            children: [
              _buildSummary(context, view),
              _buildClassify(context, view),
              _buildAdvances(context, view),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 报表

  Widget _buildSummary(BuildContext context, LedgerView view) {
    final report = buildLedgerReport(
      view,
      _period,
      trendPoints: switch (_unit) {
        ReportPeriodUnit.day => 7,
        ReportPeriodUnit.year => 5,
        _ => 6,
      },
    );
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final unit in ReportPeriodUnit.values)
              ChoiceChip(
                key: ValueKey('report-unit-${unit.name}'),
                label: Text(_unitLabel(unit)),
                selected: _unit == unit,
                onSelected: (_) => setState(() {
                  _unit = unit;
                  _period = ReportPeriod.covering(_now, unit);
                  _selectedCategory = null;
                  _selectedAccount = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              key: const ValueKey('report-period-prev'),
              onPressed: () => setState(() {
                _period = _period.shifted(-1);
                _selectedCategory = null;
                _selectedAccount = null;
              }),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                key: const ValueKey('report-period-label'),
                _periodLabel(_period),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const ValueKey('report-period-next'),
              onPressed: () => setState(() {
                _period = _period.shifted(1);
                _selectedCategory = null;
                _selectedAccount = null;
              }),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 8),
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
                    Expanded(
                      child: _SummaryMetric(
                        label: '收入',
                        cents: report.incomeCents,
                        color: theme.colorScheme.primary,
                      ),
                    ),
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
                    '\n资金转移、不计收支与垫付收回不计入合计',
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
    );
  }

  // ------------------------------------------------------------ 收支类型

  Widget _buildClassify(BuildContext context, LedgerView view) {
    final theme = Theme.of(context);
    final candidates = [
      for (final txn in view.txns)
        if (txn.categoryId == null &&
            txn.isEffective &&
            _matchesKind(txn, _classifyKind))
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
                        '${_shortDate(txn.occurredAt)} · '
                        '¥ ${Money(txn.amountCents)} · '
                        '${_accountName(txn.accountId ?? '')}',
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

  // ------------------------------------------------------------ 垫付收回

  Widget _buildAdvances(BuildContext context, LedgerView view) {
    final theme = Theme.of(context);
    final candidates = matchAdvances(view);
    final bestByBorrow = <String, AdvanceMatchCandidate>{};
    for (final candidate in candidates) {
      bestByBorrow.putIfAbsent(candidate.borrowId, () => candidate);
    }
    final autoReady = candidates.any((item) => item.score >= 2);
    final txnById = {for (final txn in view.txns) txn.id: txn};
    final open = view.advances.where(
      (borrow) =>
          !borrow.isInternal &&
          !borrow.isSettled &&
          !borrow.cancelled &&
          borrow.outstandingCents > 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${open.length} 笔未结 · '
                  '${candidates.length} 条收回候选',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              FilledButton.tonal(
                key: const ValueKey('report-advance-auto'),
                onPressed: autoReady ? _autoMatchAdvances : null,
                child: const Text('自动匹配'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Text(
            '按金额、时间窗与对方自动关联收回 / 还款流水；'
            '溢余只把多出的部分计入收入。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: open.isEmpty
              ? const _ReportEmpty(
                  title: '没有未结的垫付',
                  message: '对外垫付结清后会自动从这里消失。',
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  children: [
                    for (final borrow in open)
                      _AdvanceMatchCard(
                        key: ValueKey('report-advance-${borrow.id}'),
                        borrow: borrow,
                        candidate: bestByBorrow[borrow.id],
                        txn: txnById[bestByBorrow[borrow.id]?.txnId],
                        onLink: () => _linkAdvance(bestByBorrow[borrow.id]!),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _autoMatchAdvances() async {
    try {
      final report = await AdvanceMatchUseCase(session: widget.session)();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            report.matched == 0 ? '没有可自动匹配的收回流水' : '已自动关联 ${report.matched} 笔',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('自动匹配失败：$error')));
      }
    }
  }

  Future<void> _linkAdvance(AdvanceMatchCandidate candidate) async {
    try {
      await AdvanceUseCase(session: widget.session).settle(
        borrowId: candidate.borrowId,
        amountCents: candidate.settleCents,
        txnId: candidate.txnId,
      );
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已关联收回流水')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('关联失败：$error')));
      }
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

class _AdvanceMatchCard extends StatelessWidget {
  const _AdvanceMatchCard({
    super.key,
    required this.borrow,
    required this.onLink,
    this.candidate,
    this.txn,
  });

  final Borrow borrow;
  final AdvanceMatchCandidate? candidate;
  final Txn? txn;
  final VoidCallback onLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = borrow.externalParty ?? borrow.reason;
    final found = candidate;
    final matched = txn;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LedgerGlassCard(
        kind: ThemeComponentKind.reportCard,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    borrow.isPayable
                        ? Icons.arrow_upward
                        : Icons.arrow_downward,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Text(
                    '${borrow.isPayable ? '待还' : '待收'} '
                    '¥ ${Money(borrow.outstandingCents)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${borrow.isPayable ? '借入' : '垫付'} '
                '${_shortDate(borrow.borrowedAt)}'
                '${borrow.dueAt == null ? '' : ' · 约定 ${_shortDate(borrow.dueAt!)}'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (found != null && matched != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: context.ledgerShapes.chipRadius,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '疑似${borrow.isPayable ? '还款' : '收回'}：'
                              '${matched.displayTitle} '
                              '¥ ${Money(matched.amountCents)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                            Text(
                              '${_shortDate(matched.occurredAt)}'
                              '${found.surplusCents > 0 ? ' · 溢余 ¥ ${Money(found.surplusCents)} 计入收入' : ''}'
                              '${found.settleCents < borrow.outstandingCents ? ' · 部分收回' : ''}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        key: ValueKey('report-advance-link-${borrow.id}'),
                        onPressed: onLink,
                        child: const Text('关联'),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                const SizedBox(height: 6),
                Text(
                  '暂无可匹配的${borrow.isPayable ? '还款' : '入账'}流水',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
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
  _ReportSection.advances => '垫付收回',
};

String _unitLabel(ReportPeriodUnit unit) => switch (unit) {
  ReportPeriodUnit.day => '日',
  ReportPeriodUnit.week => '周',
  ReportPeriodUnit.month => '月',
  ReportPeriodUnit.quarter => '季',
  ReportPeriodUnit.year => '年',
};

String _periodLabel(ReportPeriod period) => switch (period.unit) {
  ReportPeriodUnit.day =>
    '${period.start.year} 年 ${period.start.month} 月 ${period.start.day} 日',
  ReportPeriodUnit.week => _weekPeriodLabel(period),
  ReportPeriodUnit.month => '${period.start.year} 年 ${period.start.month} 月',
  ReportPeriodUnit.quarter =>
    '${period.start.year} 年 Q${((period.start.month - 1) ~/ 3) + 1}',
  ReportPeriodUnit.year => '${period.start.year} 年',
};

String _weekPeriodLabel(ReportPeriod period) {
  final start = period.start;
  final end = period.end.subtract(const Duration(days: 1));
  final startLabel = '${start.year} 年 ${start.month} 月 ${start.day} 日';
  final endLabel = end.year == start.year
      ? '${end.month} 月 ${end.day} 日'
      : '${end.year} 年 ${end.month} 月 ${end.day} 日';
  return '$startLabel 至 $endLabel';
}

String _shortDate(DateTime at) =>
    '${at.year}-${_two(at.month)}-${_two(at.day)}';

String _two(int value) => value.toString().padLeft(2, '0');
