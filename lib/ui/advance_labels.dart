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
};

String advanceStateLabel(AdvanceKind? kind, AdvanceState? state) {
  if (state == null) return '';
  if (kind == AdvanceKind.internalTransfer || kind == AdvanceKind.loan) {
    return switch (state) {
      AdvanceState.claimable => kind == AdvanceKind.loan ? '待收回' : '待补回',
      AdvanceState.pending => kind == AdvanceKind.loan ? '待收回' : '待补回',
      AdvanceState.partiallySettled =>
        kind == AdvanceKind.loan ? '部分收回' : '部分补回',
      AdvanceState.settled => kind == AdvanceKind.loan ? '已收回' : '已补回',
      AdvanceState.writtenOff => '已核销',
      AdvanceState.cancelled => '已取消',
    };
  }
  return switch (state) {
    AdvanceState.claimable => '可报销',
    AdvanceState.pending => '待报销',
    AdvanceState.partiallySettled => '部分报销',
    AdvanceState.settled => '已报销',
    AdvanceState.writtenOff => '已核销',
    AdvanceState.cancelled => '已取消',
  };
}

String advanceRoleLabel(AdvanceRole role, AdvanceKind? kind) => switch (role) {
  AdvanceRole.none => '',
  AdvanceRole.origin => kind == AdvanceKind.loan ? '借出' : '垫付',
  AdvanceRole.settlement => '报销到账',
  AdvanceRole.writeOff => '核销垫付',
};

String statsBasisLabel(StatsBasis basis) => switch (basis) {
  StatsBasis.economic => '经济实质',
  StatsBasis.cashFlow => '现金流',
};

String categoryKindLabel(CategoryKind kind) => switch (kind) {
  CategoryKind.expense => '支出',
  CategoryKind.income => '收入',
};
