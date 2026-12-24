import '../domain/model/category.dart';
import '../domain/model/ledger_view.dart';

String categorySourceLabel(CategorySource source) => switch (source) {
  CategorySource.none => '',
  CategorySource.bill => '账单分类',
  CategorySource.keyword => '关键词',
  CategorySource.merchant => '商户记忆',
  CategorySource.user => '手动',
};

String advanceKindLabel(AdvanceKind kind) => switch (kind) {
  AdvanceKind.reimbursement => '报销垫付',
  AdvanceKind.internalTransfer => '需补回的资金流转',
  AdvanceKind.loan => '借出',
  AdvanceKind.other => '垫付',
  AdvanceKind.debt => '借入',
};

String advanceStateLabel(AdvanceKind? kind, AdvanceState? state) {
  if (state == null) return '';
  final internal = kind == AdvanceKind.internalTransfer;
  final payable = kind == AdvanceKind.debt;
  if (payable) {
    return switch (state) {
      AdvanceState.claimable || AdvanceState.pending => '待还',
      AdvanceState.partiallySettled => '部分还款',
      AdvanceState.settled => '已还清',
      AdvanceState.writtenOff => '已结束',
      AdvanceState.cancelled => '已取消',
    };
  }
  return switch (state) {
    AdvanceState.claimable || AdvanceState.pending => internal ? '待补回' : '待收回',
    AdvanceState.partiallySettled => internal ? '部分补回' : '部分收回',
    AdvanceState.settled => internal ? '已补回' : '已收回',
    AdvanceState.writtenOff => '已结束',
    AdvanceState.cancelled => internal ? '已取消' : '已结束',
  };
}

String advanceRoleLabel(AdvanceRole role, AdvanceKind? kind) => switch (role) {
  AdvanceRole.none => '',
  AdvanceRole.origin => switch (kind) {
    AdvanceKind.loan => '借出',
    AdvanceKind.debt => '借入',
    _ => '垫付',
  },
  AdvanceRole.settlement => switch (kind) {
    AdvanceKind.internalTransfer => '补回',
    AdvanceKind.debt => '还款',
    _ => '收回',
  },
};

/// 流水行上的往来标记：欠条结清后统一标出「已结清」，结算流水也带状态。
String advanceFlowLabel(
  AdvanceRole role,
  AdvanceKind? kind,
  AdvanceState? state,
) {
  final base = advanceRoleLabel(role, kind);
  if (base.isEmpty) return base;
  if (state == AdvanceState.settled) return '$base · 已结清';
  if (role == AdvanceRole.origin) {
    final stateText = advanceStateLabel(kind, state);
    return stateText.isEmpty ? base : '$base · $stateText';
  }
  if (state == AdvanceState.partiallySettled) return '$base · 部分';
  return base;
}

String categoryKindLabel(CategoryKind kind) => switch (kind) {
  CategoryKind.expense => '支出',
  CategoryKind.income => '收入',
};
