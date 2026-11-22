import 'model/forecast_view.dart';
import 'model/ledger_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';

export 'model/forecast_view.dart';

const _countedStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.partiallySettled,
};

ForecastView deriveForecast({
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime from,
  required DateTime to,
}) {
  final accountIds = [
    for (final account in ledger.accounts)
      if (!account.deleted) account.id,
  ];
  final endingBalances = {
    for (final accountId in accountIds)
      accountId: ledger.balancesCents[accountId] ?? 0,
  };
  final minimumBalances = {...endingBalances};
  final datedFlows = <({FutureFlow flow, DateTime at, int remainingCents})>[];
  var expectedIncome = 0;
  var expectedExpense = 0;
  var unplacedIncome = 0;
  var unplacedExpense = 0;

  for (final flow in planning.flows) {
    if (!_countedStates.contains(flow.state)) continue;
    final remaining = flow.spec.amount.expectedCents - flow.settledCents;
    if (remaining <= 0) continue;
    final at = flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
    if (at == null) {
      if (flow.spec.direction == PlanDirection.inflow) {
        unplacedIncome += remaining;
      } else {
        unplacedExpense += remaining;
      }
      continue;
    }
    datedFlows.add((flow: flow, at: at, remainingCents: remaining));
  }

  datedFlows.sort((a, b) {
    final byDate = a.at.compareTo(b.at);
    return byDate != 0 ? byDate : a.flow.spec.id.compareTo(b.flow.spec.id);
  });

  for (final item in datedFlows) {
    if (item.at.isBefore(from) || !item.at.isBefore(to)) continue;
    final isIncome = item.flow.spec.direction == PlanDirection.inflow;
    if (isIncome) {
      expectedIncome += item.remainingCents;
    } else {
      expectedExpense += item.remainingCents;
    }
    final accountId = item.flow.spec.accountId;
    if (accountId == null || !endingBalances.containsKey(accountId)) continue;
    final balance =
        endingBalances[accountId]! +
        (isIncome ? item.remainingCents : -item.remainingCents);
    endingBalances[accountId] = balance;
    if (balance < minimumBalances[accountId]!) {
      minimumBalances[accountId] = balance;
    }
  }

  final accounts = [
    for (final accountId in accountIds)
      AccountForecast(
        accountId: accountId,
        currentBalanceCents: ledger.balancesCents[accountId] ?? 0,
        endingBalanceCents: endingBalances[accountId]!,
        minimumBalanceCents: minimumBalances[accountId]!,
      ),
  ]..sort((a, b) => a.accountId.compareTo(b.accountId));

  return ForecastView(
    from: from,
    to: to,
    expectedIncomeCents: expectedIncome,
    expectedExpenseCents: expectedExpense,
    unplacedIncomeCents: unplacedIncome,
    unplacedExpenseCents: unplacedExpense,
    accounts: List.unmodifiable(accounts),
  );
}
