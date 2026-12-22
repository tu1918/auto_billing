import 'model/budget_view.dart';
import 'model/ledger_view.dart';

/// 某条预算在 [start, endExclusive) 期间被垫付占用的明细。
///
/// 占用金额取垫付当前未结余额：报销到账（已还）或核销后自动减少 / 释放，
/// 未报销差额继续占用。待还（借入）不占用分配预算。
List<BudgetAdvanceOccupation> advanceOccupationsIn({
  required Iterable<Borrow> borrows,
  required String planId,
  required DateTime start,
  required DateTime endExclusive,
}) {
  final result = <BudgetAdvanceOccupation>[];
  for (final borrow in borrows) {
    if (borrow.budgetId != planId) continue;
    if (borrow.isPayable || borrow.cancelled) continue;
    if (borrow.borrowedAt.isBefore(start)) continue;
    if (!borrow.borrowedAt.isBefore(endExclusive)) continue;
    final cents = borrow.outstandingCents;
    if (cents <= 0) continue;
    final party = borrow.externalParty?.trim() ?? '';
    result.add(
      BudgetAdvanceOccupation(
        borrowId: borrow.id,
        label: party.isEmpty ? borrow.reason : party,
        cents: cents,
      ),
    );
  }
  return result;
}

int occupiedCentsOf(Iterable<BudgetAdvanceOccupation> occupations) =>
    occupations.fold(0, (sum, item) => sum + item.cents);