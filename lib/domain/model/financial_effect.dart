/// 统计口径。默认经济实质；现金流视图下垫付 / 结算按实际进出计入。
enum StatsBasis { economic, cashFlow }

/// 一笔真实流水对账户、经济实质和现金流三个维度的财务效果。
final class TxnEffects {
  const TxnEffects({
    required this.accountDeltaCents,
    required this.economicIncomeCents,
    required this.economicExpenseCents,
    required this.cashIncomeCents,
    required this.cashExpenseCents,
  });

  final int accountDeltaCents;
  final int economicIncomeCents;
  final int economicExpenseCents;
  final int cashIncomeCents;
  final int cashExpenseCents;

  int incomeUnder(StatsBasis basis) => switch (basis) {
    StatsBasis.economic => economicIncomeCents,
    StatsBasis.cashFlow => cashIncomeCents,
  };

  int expenseUnder(StatsBasis basis) => switch (basis) {
    StatsBasis.economic => economicExpenseCents,
    StatsBasis.cashFlow => cashExpenseCents,
  };
}
