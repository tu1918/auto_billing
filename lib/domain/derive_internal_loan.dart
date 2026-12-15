import 'model/evidence.dart';
import 'model/internal_loan.dart';
import 'model/op.dart';

InternalLoanView deriveInternalLoanView(Evidence evidence) {
  final loans = <String, InternalLoan>{};
  final repaid = <String, int>{};
  final forgiven = <String, int>{};
  for (final op in evidence.decisions) {
    switch (op) {
      case InternalLoanOpened(:final loan):
        loans[loan.id] = loan;
      case InternalLoanRepaid(:final loanId, :final amountCents):
        repaid.update(
          loanId,
          (value) => value + amountCents,
          ifAbsent: () => amountCents,
        );
      case InternalLoanForgiven(:final loanId, :final amountCents):
        forgiven.update(
          loanId,
          (value) => value + amountCents,
          ifAbsent: () => amountCents,
        );
      default:
        break;
    }
  }
  return InternalLoanView(loans: loans, repaid: repaid, forgiven: forgiven);
}
