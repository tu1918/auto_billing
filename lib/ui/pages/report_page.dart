import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/advance_match.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/edit_txn.dart';
import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/rules/advance_match.dart';
import '../../domain/rules/report.dart';
import '../../domain/rules/report_table.dart';
import '../../domain/theme/theme_tokens.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/source_badge.dart';

/// 报表页：表格、报表与收支类型共用一页；筛选与排序只存在页面 state。
final class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.session,
    this.onTxnTap,
    this.editTxn,
  });

  final LedgerSession session;
  final void Function(Txn txn)? onTxnTap;
  final EditTxnUseCase? editTxn;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

enum _ReportSection { table, summary, classify, advances }

enum _RangePreset { all, thisMonth, lastMonth, recent90, custom }

class _ReportPageState extends State<ReportPage> {
  _ReportSection _section = _ReportSection.table;

  ReportTableFilter _filter = const ReportTableFilter();
  ReportColumn _sort = ReportColumn.time;
  bool _descending = true;
  _RangePreset _preset = _RangePreset.all;
  DateTimeRange? _custom;

  ReportPeriodUnit _unit = ReportPeriodUnit.month;
  late ReportPeriod _period = ReportPeriod.covering(widget.session.now, _unit);

  CategoryKind _classifyKind = CategoryKind.expense;
  final Set<String> _classifySelected = {};

  LedgerView get _view => widget.session.view;

  DateTime get _now => widget.session.now;

  DateTimeRange? get _range {
    final now = _now;
    switch (_preset) {
      case _RangePreset.all:
        return null;
      case _RangePreset.thisMonth:
        return DateTimeRange(
          start: DateTime(now.year, now.month, 1),
          end: DateTime(now.year, now.month + 1, 1),
        );
      case _RangePreset.lastMonth:
        return DateTimeRange(
          start: DateTime(now.year, now.month - 1, 1),
          end: DateTime(now.year, now.month, 1),
        );
      case _RangePreset.recent90:
        final today = DateTime(now.year, now.month, now.day);
        return DateTimeRange(
          start: today.subtract(const Duration(days: 89)),
          end: today.add(const Duration(days: 1)),
        );
      case _RangePreset.custom:
        return _custom;
    }
  }

  ReportTableFilter get _effectiveFilter {
    final range = _range;
    return _filter.copyWith(
      clearDates: range == null,
      start: range?.start,
      end: range?.end,
    );
  }

  List<Txn> get _tableRows => reportTableTxns(
    _view,
    _effectiveFilter,
    sort: _sort,
    descending: _descending,
  );

  String _accountName(String accountId) {
    for (final account in _view.accounts) {
      if (account.id == accountId) return account.displayName;
    }
    return accountId.replaceFirst('acct:', '');
  }

  Future<void> _selectPreset(_RangePreset preset) async {
    if (preset != _RangePreset.custom) {
      setState(() => _preset = preset);
      return;
    }
    final today = DateTime(_now.year, _now.month, _now.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(_now.year + 1, 12, 31),
      initialDateRange:
          _custom ??
          DateTimeRange(
            start: today.subtract(const Duration(days: 29)),
            end: today,
          ),
      helpText: '选择报表时间范围',
      cancelText: '取消',
      confirmText: '确定',
      saveText: '确定',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _custom = DateTimeRange(
        start: DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        ),
        end: DateTime(picked.end.year, picked.end.month, picked.end.day + 1),
      );
      _preset = _RangePreset.custom;
    });
  }

  void _setSection(_ReportSection section) {
    setState(() => _section = section);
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
              _buildTable(context, view),
              _buildSummary(context, view),
              _buildClassify(context, view),
              _buildAdvances(context, view),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 表格

  Widget _buildTable(BuildContext context, LedgerView view) {
    final rows = _tableRows;
    final theme = Theme.of(context);
    final income = rows.fold<int>(
      0,
      (sum, txn) => sum + txn.countedIncomeCentsUnder(StatsBasis.economic),
    );
    final expense = rows.fold<int>(
      0,
      (sum, txn) => sum + txn.countedExpenseCentsUnder(StatsBasis.economic),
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
                  '${rows.length} 笔 · 收入 ¥ ${Money(income)} · '
                  '支出 ¥ ${Money(expense)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              TextButton.icon(
                key: const ValueKey('report-open-filters'),
                onPressed: _openFilters,
                icon: const Icon(Icons.tune, size: 18),
                label: Text(
                  _effectiveFilter.activeCount == 0
                      ? '筛选'
                      : '筛选 ${_effectiveFilter.activeCount}',
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              Text('排序', style: theme.textTheme.labelMedium),
              const SizedBox(width: 8),
              DropdownButton<ReportColumn>(
                key: const ValueKey('report-sort-column'),
                value: _sort,
                underline: const SizedBox.shrink(),
                isDense: true,
                items: [
                  for (final column in ReportColumn.values)
                    DropdownMenuItem(
                      value: column,
                      child: Text(_columnLabel(column)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _sort = value);
                },
              ),
              IconButton(
                key: const ValueKey('report-sort-direction'),
                tooltip: _descending ? '当前降序' : '当前升序',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _descending = !_descending),
                icon: Icon(_descending ? Icons.south : Icons.north, size: 18),
              ),
            ],
          ),
        ),
        _RangeChips(preset: _preset, onSelected: _selectPreset),
        Expanded(
          child: rows.isEmpty
              ? const _ReportEmpty(
                  title: '没有符合条件的流水',
                  message: '换一个时间、收支或金额条件试试。',
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final txn = rows[index];
                    return _TableRow(
                      key: ValueKey('report-row-${txn.id}'),
                      txn: txn,
                      category: view.categories.pathOf(txn.categoryId) ?? '未分类',
                      account: _accountName(txn.accountId),
                      onTap: widget.onTxnTap == null
                          ? null
                          : () => widget.onTxnTap!(txn),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _openFilters() async {
    final tree = _view.categories;
    final roots = [
      ...tree.rootsOf(CategoryKind.expense),
      ...tree.rootsOf(CategoryKind.income),
    ];
    final minController = TextEditingController(
      text: _filter.minCents == null ? '' : Money(_filter.minCents!).toString(),
    );
    final maxController = TextEditingController(
      text: _filter.maxCents == null ? '' : Money(_filter.maxCents!).toString(),
    );
    await showLedgerModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          void update(VoidCallback fn) {
            setSheetState(fn);
            if (mounted) setState(fn);
          }

          void applyAmount() {
            final min = Money.tryParse(minController.text)?.cents;
            final max = Money.tryParse(maxController.text)?.cents;
            update(
              () => _filter = _filter.copyWith(
                minCents: min != null && min >= 0 ? min : null,
                maxCents: max != null && max >= 0 ? max : null,
                clearAmount: min == null && max == null,
              ),
            );
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Text(
                    '时间',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final preset in _RangePreset.values)
                        ChoiceChip(
                          label: Text(_presetLabel(preset)),
                          selected: _preset == preset,
                          onSelected: (_) async {
                            await _selectPreset(preset);
                            if (sheetContext.mounted) setSheetState(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '收支',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final flow in ReportFlowFilter.values)
                        ChoiceChip(
                          key: ValueKey('report-flow-${flow.name}'),
                          label: Text(_flowLabel(flow)),
                          selected: _filter.flow == flow,
                          onSelected: (_) => update(
                            () => _filter = _filter.copyWith(flow: flow),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '类目',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ChoiceChip(
                        label: const Text('全部类目'),
                        selected: _filter.categoryId == null,
                        onSelected: (_) => update(
                          () => _filter = _filter.copyWith(clearCategory: true),
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('未分类'),
                        selected: _filter.categoryId == uncategorizedFilterId,
                        onSelected: (_) => update(
                          () => _filter = _filter.copyWith(
                            categoryId: uncategorizedFilterId,
                          ),
                        ),
                      ),
                      for (final root in roots)
                        ChoiceChip(
                          label: Text(
                            '${categoryKindLabel(root.kind)} · ${root.name}',
                          ),
                          selected: _filter.categoryId == root.id,
                          onSelected: (_) => update(
                            () =>
                                _filter = _filter.copyWith(categoryId: root.id),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '账户',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ChoiceChip(
                        label: const Text('全部账户'),
                        selected: _filter.accountId == null,
                        onSelected: (_) => update(
                          () => _filter = _filter.copyWith(clearAccount: true),
                        ),
                      ),
                      for (final account in _view.accounts)
                        if (!account.deleted)
                          ChoiceChip(
                            label: Text(account.displayName),
                            selected: _filter.accountId == account.id,
                            onSelected: (_) => update(
                              () => _filter = _filter.copyWith(
                                accountId: account.id,
                              ),
                            ),
                          ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '来源',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ChoiceChip(
                        label: const Text('全部来源'),
                        selected: _filter.source == null,
                        onSelected: (_) => update(
                          () => _filter = _filter.copyWith(clearSource: true),
                        ),
                      ),
                      for (final source in TxnSource.values)
                        ChoiceChip(
                          label: Text(sourceLabel(source)),
                          selected: _filter.source == source,
                          onSelected: (_) => update(
                            () => _filter = _filter.copyWith(source: source),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '金额区间（元）',
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: minController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: '最低',
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Text('至'),
                      ),
                      Expanded(
                        child: TextField(
                          controller: maxController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: '最高',
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('report-apply-amount'),
                        onPressed: applyAmount,
                        child: const Text('应用'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      TextButton(
                        key: const ValueKey('report-clear-filters'),
                        onPressed: () => update(() {
                          _filter = const ReportTableFilter();
                          _preset = _RangePreset.all;
                          _custom = null;
                        }),
                        child: const Text('清除全部'),
                      ),
                      const Spacer(),
                      FilledButton.tonal(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        child: const Text('完成'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    minController.dispose();
    maxController.dispose();
  }

  // ---------------------------------------------------------------- 报表

  Widget _buildSummary(BuildContext context, LedgerView view) {
    final report = buildLedgerReport(
      view,
      _period,
      trendPoints: _unit == ReportPeriodUnit.year ? 5 : 6,
    );
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        Row(
          children: [
            for (final unit in ReportPeriodUnit.values)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(_unitLabel(unit)),
                  selected: _unit == unit,
                  onSelected: (_) => setState(() {
                    _unit = unit;
                    _period = ReportPeriod.covering(_now, unit);
                  }),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              key: const ValueKey('report-period-prev'),
              onPressed: () => setState(() => _period = _period.shifted(-1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                _periodLabel(_period),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const ValueKey('report-period-next'),
              onPressed: () => setState(() => _period = _period.shifted(1)),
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
                    Expanded(
                      child: _SummaryMetric(
                        label: '结余',
                        cents: report.balanceCents,
                        color: report.balanceCents >= 0
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.error,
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
        _TrendCard(report: report),
        const SizedBox(height: 20),
        _ReportSectionTitle(
          title: '类目占比',
          subtitle: '支出 ¥ ${Money(report.expenseCents)}',
        ),
        const SizedBox(height: 8),
        _ShareCard(
          rows: [
            for (final item in report.categoryShares)
              (
                label: item.label,
                cents: item.cents,
                share: item.shareOf(report.expenseCents),
              ),
          ],
          empty: '这个周期没有支出',
        ),
        const SizedBox(height: 20),
        const _ReportSectionTitle(title: '账户占比', subtitle: '资金去向'),
        const SizedBox(height: 8),
        _ShareCard(
          rows: [
            for (final item in report.accountShares)
              (
                label: item.name,
                cents: item.cents,
                share: item.shareOf(report.expenseCents),
              ),
          ],
          empty: '这个周期没有支出',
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
                      title: Text(
                        txn.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${_shortDate(txn.occurredAt)} · '
                        '¥ ${Money(txn.amountCents)} · '
                        '${_accountName(txn.accountId)}',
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

class _RangeChips extends StatelessWidget {
  const _RangeChips({required this.preset, required this.onSelected});

  final _RangePreset preset;
  final ValueChanged<_RangePreset> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Row(
        children: [
          for (final item in _RangePreset.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(_presetLabel(item)),
                selected: preset == item,
                onSelected: (_) => onSelected(item),
              ),
            ),
        ],
      ),
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow({
    super.key,
    required this.txn,
    required this.category,
    required this.account,
    this.onTap,
  });

  final Txn txn;
  final String category;
  final String account;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inflow = txn.direction == Direction.inflow;
    final amountColor = switch (txn.flow) {
      FlowKind.transfer => colors.onSurfaceVariant,
      FlowKind.excluded => colors.onSurfaceVariant,
      _ => inflow ? colors.primary : colors.error,
    };
    final detail = [
      _shortDate(txn.occurredAt),
      category,
      account,
      sourcesLabel(txn.sources),
    ].where((item) => item.isNotEmpty).join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    txn.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    detail,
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
            Text(
              '${inflow ? '+' : '-'}¥ ${Money(txn.amountCents)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: amountColor,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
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
        Text(
          '¥ ${Money(cents)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.report});

  final LedgerReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final peak = report.trend.fold<int>(
      1,
      (max, point) =>
          math.max(max, math.max(point.incomeCents, point.expenseCents)),
    );
    return LedgerGlassCard(
      kind: ThemeComponentKind.reportCard,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            for (final point in report.trend)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 78,
                          child: Text(
                            _shortPeriodLabel(point.period),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        Expanded(
                          child: _TrendBar(
                            ratio: point.incomeCents / peak,
                            color: colors.primary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 74,
                          child: Text(
                            Money(point.incomeCents).toString(),
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const SizedBox(width: 78),
                        Expanded(
                          child: _TrendBar(
                            ratio: point.expenseCents / peak,
                            color: colors.error,
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 74,
                          child: Text(
                            Money(point.expenseCents).toString(),
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.error,
                            ),
                          ),
                        ),
                      ],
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

class _TrendBar extends StatelessWidget {
  const _TrendBar({required this.ratio, required this.color});

  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: context.ledgerShapes.smallRadius,
      child: SizedBox(
        height: 6,
        child: LinearProgressIndicator(
          value: ratio.clamp(0, 1),
          backgroundColor: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest,
          valueColor: AlwaysStoppedAnimation(color),
        ),
      ),
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.rows, required this.empty});

  final List<({String label, int cents, double share})> rows;
  final String empty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (rows.isEmpty) {
      return LedgerGlassCard(
        kind: ThemeComponentKind.reportCard,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(empty, style: theme.textTheme.bodySmall),
        ),
      );
    }
    return LedgerGlassCard(
      kind: ThemeComponentKind.reportCard,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: Column(
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            row.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${(row.share * 100).toStringAsFixed(1)}% · '
                          '¥ ${Money(row.cents)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: context.ledgerShapes.smallRadius,
                      child: LinearProgressIndicator(
                        value: row.share.clamp(0, 1),
                        minHeight: 5,
                        backgroundColor: colors.surfaceContainerHighest,
                        valueColor: AlwaysStoppedAnimation(colors.primary),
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
  _ReportSection.table => '表格',
  _ReportSection.summary => '报表',
  _ReportSection.classify => '收支类型',
  _ReportSection.advances => '垫付收回',
};

String _presetLabel(_RangePreset preset) => switch (preset) {
  _RangePreset.all => '全部',
  _RangePreset.thisMonth => '本月',
  _RangePreset.lastMonth => '上月',
  _RangePreset.recent90 => '近 90 天',
  _RangePreset.custom => '自定义',
};

String _columnLabel(ReportColumn column) => switch (column) {
  ReportColumn.time => '时间',
  ReportColumn.amount => '金额',
  ReportColumn.category => '类目',
  ReportColumn.account => '账户',
  ReportColumn.counterparty => '对方',
  ReportColumn.source => '来源',
};

String _flowLabel(ReportFlowFilter flow) => switch (flow) {
  ReportFlowFilter.all => '全部',
  ReportFlowFilter.expense => '支出',
  ReportFlowFilter.income => '收入',
  ReportFlowFilter.transfer => '资金转移',
  ReportFlowFilter.excluded => '不计收支',
};

String _unitLabel(ReportPeriodUnit unit) => switch (unit) {
  ReportPeriodUnit.month => '月',
  ReportPeriodUnit.quarter => '季',
  ReportPeriodUnit.year => '年',
};

String _periodLabel(ReportPeriod period) => switch (period.unit) {
  ReportPeriodUnit.month => '${period.start.year} 年 ${period.start.month} 月',
  ReportPeriodUnit.quarter =>
    '${period.start.year} 年 Q${((period.start.month - 1) ~/ 3) + 1}',
  ReportPeriodUnit.year => '${period.start.year} 年',
};

String _shortPeriodLabel(ReportPeriod period) => switch (period.unit) {
  ReportPeriodUnit.month => '${period.start.year}-${_two(period.start.month)}',
  ReportPeriodUnit.quarter =>
    '${period.start.year} Q${((period.start.month - 1) ~/ 3) + 1}',
  ReportPeriodUnit.year => '${period.start.year}',
};

String _shortDate(DateTime at) =>
    '${at.year}-${_two(at.month)}-${_two(at.day)}';

String _two(int value) => value.toString().padLeft(2, '0');
