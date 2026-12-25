import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../category_visuals.dart';

/// 流水在列表和详情里共用同一个图标规则：普通收支优先显示末级分类，
/// 没有分类时才回退到方向箭头；特殊交易类型使用各自的专用图标。
IconData txnIconOf(Txn txn, {CategoryTree? categories}) {
  if (txn.flow == FlowKind.expense || txn.flow == FlowKind.income) {
    return _categoryIconOf(txn, categories) ??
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

IconData? _categoryIconOf(Txn txn, CategoryTree? categories) {
  final node = categories?.byId(txn.categoryId);
  final custom = categoryIconDataOfKey(node?.iconKey);
  if (custom != null) return custom;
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
/// 流水行 / 详情里的分类图标组件：自定义 emoji 用文字，其余用 Material 图标。
Widget txnIconWidget(
  Txn txn, {
  CategoryTree? categories,
  required double size,
  Color? color,
}) {
  final emoji = categoryEmojiOfKey(categories?.byId(txn.categoryId)?.iconKey);
  if (emoji != null) {
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: Text(
        emoji,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: size, height: 1.1, color: color),
      ),
    );
  }
  return Icon(txnIconOf(txn, categories: categories), size: size, color: color);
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
