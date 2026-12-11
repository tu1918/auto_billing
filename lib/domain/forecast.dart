import 'model/forecast_view.dart';
import 'model/ledger_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';

export 'model/forecast_view.dart';

const _countedStates = {
  FutureFlowState.planned,
  FutureFlowState.due,

  /// 逾期的期次在结清、跳过、取消之前仍然进预测。
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

final class _ForecastEvent {
  const _ForecastEvent(
    this.at,
    this.accountId,
    this.deltaCents,
    this.flowId,
  );

  final DateTime at;

  /// 账户不存在（已删除）时只算合计，不动余额。
  final String? accountId;
  final int deltaCents;
  final String flowId;
}

/// 预测与实际报表用同一张口径表（类型 → 进不进收支）：
/// 收支类进合计；转移按转出腿计一次；归还只把本金单独记一组，
/// 利息分别并入收入 / 支出。落点取保守的一端：流出放在首日，
/// 流入放在末日，点时间的期次两端相同。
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
  final events = <_ForecastEvent>[];
  var expectedIncome = 0;
  var expectedExpense = 0;
  var expectedTransfer = 0;
  var expectedRepayment = 0;
  var unplacedIncome = 0;
  var unplacedExpense = 0;

  for (final flow in planning.flows) {
    if (!_countedStates.contains(flow.state)) continue;
    final spec = flow.spec;
    final remaining = spec.amount.expectedCents - flow.settledCents;
    if (remaining <= 0) continue;

    // 期次的保守落点：流出看首日，流入看末日。
    final firstDay = spec.expectedAt ?? spec.expectedWindow?.from;
    final lastDay = spec.expectedAt ?? spec.expectedWindow?.to;
    if (firstDay == null || lastDay == null) {
      // 日期未定：只有收支类进合计，其他类型没有日期的不进账户预测。
      switch (spec.kind) {
        case PlanKind.income:
          unplacedIncome += remaining;
        case PlanKind.expense:
          unplacedExpense += remaining;
        case PlanKind.transfer ||
            PlanKind.receivable ||
            PlanKind.payable:
          break;
      }
      continue;
    }

    final principal = spec.kind.isAdvance ? spec.principalOf(remaining) : remaining;
    final interest = remaining - principal;

    switch (spec.kind) {
      case PlanKind.expense:
        if (_inWindow(firstDay, from: from, to: to)) {
          expectedExpense += remaining;
        }
        events.add(_ForecastEvent(firstDay, spec.accountId, -remaining, spec.id));
      case PlanKind.income:
        if (_inWindow(lastDay, from: from, to: to)) {
          expectedIncome += remaining;
        }
        events.add(_ForecastEvent(lastDay, spec.accountId, remaining, spec.id));
      case PlanKind.transfer:
        // 资金转移按转出腿计一次，不进收支；两条腿都落账户。
        if (_inWindow(firstDay, from: from, to: to)) {
          expectedTransfer += remaining;
        }
        events.add(_ForecastEvent(firstDay, spec.fromAccountId, -remaining, spec.id));
        events.add(_ForecastEvent(lastDay, spec.toAccountId, remaining, spec.id));
      case PlanKind.receivable:
        // 本金是归还，不进收入；利息进收入。到账账户加整笔。
        if (_inWindow(lastDay, from: from, to: to)) {
          expectedRepayment += principal;
          expectedIncome += interest;
        }
        events.add(_ForecastEvent(lastDay, spec.accountId, remaining, spec.id));
      case PlanKind.payable:
        // 本金是归还，不进支出；利息进支出。付款账户减整笔。
        if (_inWindow(firstDay, from: from, to: to)) {
          expectedRepayment += principal;
          expectedExpense += interest;
        }
        events.add(_ForecastEvent(firstDay, spec.accountId, -remaining, spec.id));
    }
  }

  events.sort((a, b) {
    final byDate = a.at.compareTo(b.at);
    if (byDate != 0) return byDate;
    final byFlow = a.flowId.compareTo(b.flowId);
    if (byFlow != 0) return byFlow;
    return (a.accountId ?? '').compareTo(b.accountId ?? '');
  });

  for (final event in events) {
    if (!_inWindow(event.at, from: from, to: to)) continue;
    final accountId = event.accountId;
    if (accountId == null || !endingBalances.containsKey(accountId)) continue;
    final balance = endingBalances[accountId]! + event.deltaCents;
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
    expectedTransferCents: expectedTransfer,
    expectedRepaymentCents: expectedRepayment,
    unplacedIncomeCents: unplacedIncome,
    unplacedExpenseCents: unplacedExpense,
    accounts: List.unmodifiable(accounts),
  );
}

bool _inWindow(DateTime at, {required DateTime from, required DateTime to}) =>
    !at.isBefore(from) && at.isBefore(to);
