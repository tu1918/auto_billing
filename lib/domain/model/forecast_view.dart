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
    required this.unplacedIncomeCents,
    required this.unplacedExpenseCents,
    required this.accounts,
  });

  final DateTime from;
  final DateTime to;
  final int expectedIncomeCents;
  final int expectedExpenseCents;
  final int unplacedIncomeCents;
  final int unplacedExpenseCents;
  final List<AccountForecast> accounts;
}
