import 'model/category.dart';
import 'model/ledger_view.dart';

/// 类目弹层顶部「常用」区展示的最多类目数。
const frequentCategoryLimit = 5;

/// 某个收支类型下按流水笔数排序的常用类目 id，最多 [limit] 个。
///
/// 只统计同收支类型、还能选的类目：停用或已不存在的类目不进常用；
/// 笔数相同时最近用过的在前，再按类目树顺序稳定排序。
List<String> frequentCategoryIdsOf(
  LedgerView view, {
  required CategoryKind kind,
  int limit = frequentCategoryLimit,
}) {
  if (limit <= 0) return const [];
  final selectable = view.categories.selectableOf(kind);
  final allowed = {for (final category in selectable) category.id};
  final counts = <String, int>{};
  final latest = <String, DateTime>{};
  for (final txn in view.txnsOf()) {
    final id = txn.categoryId;
    if (id == null || !allowed.contains(id)) continue;
    final flow = txn.flow;
    final matchesKind = switch (kind) {
      CategoryKind.expense => flow == FlowKind.expense,
      CategoryKind.income =>
        flow == FlowKind.income || flow == FlowKind.yieldIncome,
    };
    if (!matchesKind) continue;
    counts[id] = (counts[id] ?? 0) + 1;
    final at = txn.occurredAt;
    final previous = latest[id];
    if (previous == null || at.isAfter(previous)) latest[id] = at;
  }
  if (counts.isEmpty) return const [];
  final order = <String, int>{
    for (var i = 0; i < selectable.length; i++) selectable[i].id: i,
  };
  final ids = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      if (byCount != 0) return byCount;
      final byLatest = latest[b]!.compareTo(latest[a]!);
      if (byLatest != 0) return byLatest;
      return order[a]!.compareTo(order[b]!);
    });
  return List.unmodifiable(ids.take(limit));
}
