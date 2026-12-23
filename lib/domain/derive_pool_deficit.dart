import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'model/pool_deficit.dart';

/// 上一个自然月的资金池结账：流入盖不住流出的部分就是要补回的 δ。
///
/// 已经对这个周期做过决定（补回或暂不补回）时返回空，不再重复提示。
PoolDeficitAssessment? assessPoolDeficit({
  required LedgerView ledger,
  required Evidence evidence,
  required DateTime now,
}) {
  final month = DateTime(now.year, now.month - 1);
  final periodStart = DateTime(month.year, month.month);
  final periodEnd = DateTime(month.year, month.month + 1);
  if (handledPoolDeficitPeriods(evidence).contains(_keyOf(periodStart))) {
    return null;
  }
  final flow = ledger.poolCashFlow(periodStart);
  final inflowCents = flow.incomeCents + flow.claimCollectionInCents;
  final outflowCents =
      flow.consumptionExpenseCents +
      flow.debtSettlementOutCents +
      flow.claimLendingOutCents;
  final deficit = outflowCents - inflowCents;
  if (deficit <= 0) return null;
  return PoolDeficitAssessment(
    periodStart: periodStart,
    periodEnd: periodEnd,
    outflowCents: outflowCents,
    inflowCents: inflowCents,
    deficitCents: deficit,
  );
}

/// 已经处理过的结账周期（`YYYY-MM`）。
Set<String> handledPoolDeficitPeriods(Evidence evidence) {
  final handled = <String>{};
  for (final op in evidence.decisions) {
    if (op is PoolDeficitHandled) handled.add(op.periodMonth);
  }
  return handled;
}

String _keyOf(DateTime month) =>
    '${month.year}-${month.month.toString().padLeft(2, '0')}';
