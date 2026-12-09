import 'package:flutter/material.dart';

import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../category_visuals.dart';

/// 流水在列表和详情里共用同一个图标规则：普通收支优先显示末级分类，
/// 没有分类时才回退到方向箭头；特殊交易类型使用各自的专用图标。
IconData txnIconOf(Txn txn) {
  if (txn.flow == FlowKind.expense || txn.flow == FlowKind.income) {
    return _categoryIconOf(txn) ??
        (txn.direction == Direction.inflow
            ? Icons.south_west
            : Icons.north_east);
  }
  return switch (txn.flow) {
    FlowKind.transfer => Icons.swap_horiz,
    FlowKind.investmentIn || FlowKind.investmentOut => Icons.trending_up,
    FlowKind.yieldIncome => Icons.savings_outlined,
    FlowKind.adjustment => Icons.tune,
    FlowKind.excluded => Icons.remove_circle_outline,
    FlowKind.income || FlowKind.expense => Icons.north_east,
  };
}

IconData? _categoryIconOf(Txn txn) {
  final path = txn.categoryPath?.trim();
  if (path == null || path.isEmpty) return null;
  final leaf = path.split(' / ').last.trim();
  if (leaf.isEmpty) return null;
  final kind = switch (txn.flow) {
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => CategoryKind.expense,
  };
  return categoryIconOfName(leaf, kind: kind);
}
