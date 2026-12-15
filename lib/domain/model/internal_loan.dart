import 'plan_budget.dart';

/// 临时让出的预算容量。它与普通重分配的区别是留下必须归还的关系。
final class InternalLoan {
  InternalLoan({
    required this.id,
    required this.lenderNodeId,
    required this.borrowerNodeId,
    required this.principalCents,
    required this.issuedOn,
    required DateTime repayBy,
  }) : repayBy = planBudgetDay(repayBy);

  final String id;
  final String lenderNodeId;
  final String borrowerNodeId;
  final int principalCents;
  final DateTime issuedOn;
  final DateTime repayBy;

  Map<String, Object?> toJson() => {
    'id': id,
    'lenderNodeId': lenderNodeId,
    'borrowerNodeId': borrowerNodeId,
    'principalCents': principalCents,
    'issuedOn': issuedOn.toIso8601String(),
    'repayBy': repayBy.toIso8601String(),
  };

  factory InternalLoan.fromJson(Map<String, Object?> json) => InternalLoan(
    id: json['id']! as String,
    lenderNodeId: json['lenderNodeId']! as String,
    borrowerNodeId: json['borrowerNodeId']! as String,
    principalCents: json['principalCents']! as int,
    issuedOn: DateTime.parse(json['issuedOn']! as String),
    repayBy: DateTime.parse(json['repayBy']! as String),
  );
}

final class LendBudgetCapacity {
  const LendBudgetCapacity({
    required this.lenderNodeId,
    required this.borrowerNodeId,
    required this.amountCents,
    required this.repayBy,
    required this.issuedOn,
  });

  final String lenderNodeId;
  final String borrowerNodeId;
  final int amountCents;
  final DateTime repayBy;
  final DateTime issuedOn;
}

final class RepayBorrowedCapacity {
  const RepayBorrowedCapacity({
    required this.loanId,
    required this.amountCents,
    required this.repaidOn,
  });

  final String loanId;
  final int amountCents;
  final DateTime repaidOn;
}

final class ForgiveInternalLoan {
  const ForgiveInternalLoan({
    required this.loanId,
    required this.amountCents,
    required this.forgivenOn,
    required this.reason,
  });

  final String loanId;
  final int amountCents;
  final DateTime forgivenOn;
  final String reason;
}

final class InternalLoanView {
  InternalLoanView({
    required Map<String, InternalLoan> loans,
    required Map<String, int> repaid,
    required Map<String, int> forgiven,
  }) : loans = Map.unmodifiable(loans),
       _repaid = Map.unmodifiable(repaid),
       _forgiven = Map.unmodifiable(forgiven);

  final Map<String, InternalLoan> loans;
  final Map<String, int> _repaid;
  final Map<String, int> _forgiven;

  InternalLoan? byId(String id) => loans[id];

  int repaidOf(String loanId) => _repaid[loanId] ?? 0;
  int forgivenOf(String loanId) => _forgiven[loanId] ?? 0;

  int outstandingOf(String loanId) {
    final loan = loans[loanId];
    if (loan == null) return 0;
    final value = loan.principalCents - repaidOf(loanId) - forgivenOf(loanId);
    return value < 0 ? 0 : value;
  }

  bool isOverdue(String loanId, DateTime day) {
    final loan = loans[loanId];
    if (loan == null || outstandingOf(loanId) == 0) return false;
    return planBudgetDay(day).isAfter(loan.repayBy);
  }
}
