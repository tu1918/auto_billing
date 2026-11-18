import '../model/category.dart';
import '../model/ledger_view.dart';

const String uncategorizedFilterId = '__uncategorized__';

enum ReportColumn { time, amount, category, account, counterparty, source }

enum ReportFlowFilter { all, expense, income, transfer, excluded }

/// 表格筛选条件。日期用左闭右开区间，避免跨月边界算进两天。
final class ReportTableFilter {
  const ReportTableFilter({
    this.start,
    this.end,
    this.flow = ReportFlowFilter.all,
    this.categoryId,
    this.accountId,
    this.source,
    this.minCents,
    this.maxCents,
  });

  final DateTime? start;

  /// 不含。
  final DateTime? end;
  final ReportFlowFilter flow;

  /// 根类目或 [uncategorizedFilterId]；子类目也会命中。
  final String? categoryId;
  final String? accountId;
  final TxnSource? source;
  final int? minCents;
  final int? maxCents;

  ReportTableFilter copyWith({
    DateTime? start,
    DateTime? end,
    ReportFlowFilter? flow,
    String? categoryId,
    String? accountId,
    TxnSource? source,
    int? minCents,
    int? maxCents,
    bool clearDates = false,
    bool clearCategory = false,
    bool clearAccount = false,
    bool clearSource = false,
    bool clearAmount = false,
  }) => ReportTableFilter(
    start: clearDates ? null : (start ?? this.start),
    end: clearDates ? null : (end ?? this.end),
    flow: flow ?? this.flow,
    categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
    accountId: clearAccount ? null : (accountId ?? this.accountId),
    source: clearSource ? null : (source ?? this.source),
    minCents: clearAmount ? null : (minCents ?? this.minCents),
    maxCents: clearAmount ? null : (maxCents ?? this.maxCents),
  );

  int get activeCount =>
      (start == null && end == null ? 0 : 1) +
      (flow == ReportFlowFilter.all ? 0 : 1) +
      (categoryId == null ? 0 : 1) +
      (accountId == null ? 0 : 1) +
      (source == null ? 0 : 1) +
      (minCents == null && maxCents == null ? 0 : 1);

  bool matches(Txn txn, CategoryTree categories) {
    if (start != null && txn.occurredAt.isBefore(start!)) return false;
    if (end != null && !txn.occurredAt.isBefore(end!)) return false;
    if (!_flowMatches(txn)) return false;
    final category = categoryId;
    if (category != null) {
      if (category == uncategorizedFilterId) {
        if (!_countsCategory(txn) || txn.categoryId != null) return false;
      } else if (!_inCategory(txn, category, categories)) {
        return false;
      }
    }
    if (accountId != null && txn.accountId != accountId) return false;
    if (source != null && !txn.sources.contains(source)) return false;
    if (minCents != null && txn.amountCents < minCents!) return false;
    if (maxCents != null && txn.amountCents > maxCents!) return false;
    return true;
  }

  bool _flowMatches(Txn txn) => switch (flow) {
    ReportFlowFilter.all => true,
    ReportFlowFilter.expense => txn.flow == FlowKind.expense,
    ReportFlowFilter.income =>
      txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome,
    ReportFlowFilter.transfer => txn.flow == FlowKind.transfer,
    ReportFlowFilter.excluded => txn.flow == FlowKind.excluded,
  };

  bool _countsCategory(Txn txn) =>
      txn.flow == FlowKind.expense ||
      txn.flow == FlowKind.income ||
      txn.flow == FlowKind.yieldIncome;

  bool _inCategory(Txn txn, String rootId, CategoryTree categories) {
    if (txn.categoryId == rootId) return true;
    var node = categories.byId(txn.categoryId);
    final seen = <String>{};
    while (node != null) {
      if (node.parentId == rootId) return true;
      final parentId = node.parentId;
      if (parentId == null || !seen.add(node.id)) return false;
      node = categories.byId(parentId);
    }
    return false;
  }
}

/// 表格排序。先按所选列，再按时间倒序与 id，保证顺序稳定。
List<Txn> reportTableTxns(
  LedgerView view,
  ReportTableFilter filter, {
  ReportColumn sort = ReportColumn.time,
  bool descending = true,
}) {
  final rows = [
    for (final txn in view.txns)
      if (filter.matches(txn, view.categories)) txn,
  ];
  int compare(Txn a, Txn b) {
    final result = switch (sort) {
      ReportColumn.time => a.occurredAt.compareTo(b.occurredAt),
      ReportColumn.amount => a.amountCents.compareTo(b.amountCents),
      ReportColumn.category => _categoryLabel(
        view.categories,
        a,
      ).compareTo(_categoryLabel(view.categories, b)),
      ReportColumn.account => _accountName(view, a).compareTo(
        _accountName(view, b),
      ),
      ReportColumn.counterparty =>
        a.displayTitle.compareTo(b.displayTitle),
      ReportColumn.source => _sourceRank(a).compareTo(_sourceRank(b)),
    };
    return descending ? -result : result;
  }

  rows.sort((a, b) {
    final byColumn = compare(a, b);
    if (byColumn != 0) return byColumn;
    final byTime = b.occurredAt.compareTo(a.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
  return rows;
}

String _categoryLabel(CategoryTree categories, Txn txn) =>
    categories.pathOf(txn.categoryId) ?? '未分类';

String _accountName(LedgerView view, Txn txn) {
  for (final account in view.accounts) {
    if (account.id == txn.accountId) return account.displayName;
  }
  return txn.accountId.replaceFirst('acct:', '');
}

int _sourceRank(Txn txn) {
  var rank = 99;
  for (final source in txn.sources) {
    if (source.index < rank) rank = source.index;
  }
  return rank;
}
