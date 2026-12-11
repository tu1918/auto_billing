import 'package:flutter/material.dart';

import '../../core/money.dart';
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

/// 金额前的正负号：资金转移端点腿按统计口径决定符号，其余按方向。
String txnAmountText(Txn txn) {
  final amount = Money(txn.amountCents);
  if (txn.flow == FlowKind.transfer) {
    return switch (txn.statFlow) {
      FlowKind.income => '+¥ $amount',
      FlowKind.expense => '-¥ $amount',
      _ => '¥ $amount',
    };
  }
  if (txn.flow == FlowKind.investmentIn ||
      txn.flow == FlowKind.investmentOut ||
      txn.flow == FlowKind.adjustment ||
      txn.flow == FlowKind.excluded) {
    return '¥ $amount';
  }
  return txn.direction == Direction.inflow ? '+¥ $amount' : '-¥ $amount';
}

Color? txnAmountColor(Txn txn, ColorScheme colors) {
  if (!txn.isEffective) return colors.onSurfaceVariant;
  if (txn.flow == FlowKind.transfer) {
    return switch (txn.statFlow) {
      FlowKind.income => colors.primary,
      FlowKind.expense => null,
      _ => colors.onSurfaceVariant,
    };
  }
  if (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome) {
    return colors.primary;
  }
  if (txn.flow == FlowKind.investmentIn ||
      txn.flow == FlowKind.investmentOut ||
      txn.flow == FlowKind.adjustment ||
      txn.flow == FlowKind.excluded) {
    return colors.onSurfaceVariant;
  }
  return null;
}
