final class AccountForecast {
  const AccountForecast({
    required this.accountId,
    required this.currentBalanceCents,
    required this.endingBalanceCents,
    required this.minimumBalanceCents,
  });

  final String accountId;
  final int currentBalanceCents;
  final int endingBalanceCents;
  final int minimumBalanceCents;
}

final class ForecastView {
  const ForecastView({
    required this.from,
    required this.to,
    required this.expectedIncomeCents,
    required this.expectedExpenseCents,
    required this.expectedTransferCents,
    required this.expectedRepaymentCents,
    required this.unplacedIncomeCents,
    required this.unplacedExpenseCents,
    required this.accounts,
  });

  final DateTime from;
  final DateTime to;

  /// 收支类合计。归还腿的利息已并入对应一侧。
  final int expectedIncomeCents;
  final int expectedExpenseCents;

  /// 计划中的资金转移，按转出腿计一次，不进收支。
  final int expectedTransferCents;

  /// 应收 / 应付归还里冲本金的部分，不进收支；利息已计入收支合计。
  final int expectedRepaymentCents;

  /// 日期未定的合计只统计收支；转移与归还没有日期的不进预测。
  final int unplacedIncomeCents;
  final int unplacedExpenseCents;
  final List<AccountForecast> accounts;
}
