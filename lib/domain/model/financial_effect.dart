/// 统计视角。只影响交易效果的投影，不改变账户余额。
enum StatsBasis { economic, cashFlow }

/// 账户在核算主体中的位置。
///
/// 只有 [funds] 属于资金池；[claim] 是应收，[debt] 是应付。
enum AccountKind { funds, claim, debt }

/// 一笔真实流水对三类账户余额的物理变化，以及由这些变化派生的统计投影。
///
/// 物理变化是有符号的余额变化：[debtDeltaCents] 为正表示欠款增加，
/// [claimDeltaCents] 为正表示应收增加。经济实质只读取业务金额；资金池
/// 现金只读取 [poolDeltaCents] 以及与之同时发生的结算变化。
final class TxnEffects {
  const TxnEffects({
    this.accountDeltaCents = 0,
    this.poolDeltaCents = 0,
    this.claimDeltaCents = 0,
    this.debtDeltaCents = 0,
    this.economicIncomeCents = 0,
    this.economicExpenseCents = 0,
    this.transferInCents = 0,
    this.transferOutCents = 0,
  });

  static const zero = TxnEffects();

  /// 组合同一笔业务的多条账户腿，先汇总物理变化，再统一投影。
  factory TxnEffects.combine(Iterable<TxnEffects> effects) {
    var pool = 0;
    var account = 0;
    var claim = 0;
    var debt = 0;
    var income = 0;
    var expense = 0;
    var transferIn = 0;
    var transferOut = 0;
    for (final effect in effects) {
      pool += effect.poolDeltaCents;
      account += effect.accountDeltaCents;
      claim += effect.claimDeltaCents;
      debt += effect.debtDeltaCents;
      income += effect.economicIncomeCents;
      expense += effect.economicExpenseCents;
      transferIn += effect.transferInCents;
      transferOut += effect.transferOutCents;
    }
    return TxnEffects(
      accountDeltaCents: account,
      poolDeltaCents: pool,
      claimDeltaCents: claim,
      debtDeltaCents: debt,
      economicIncomeCents: income,
      economicExpenseCents: expense,
      transferInCents: transferIn,
      transferOutCents: transferOut,
    );
  }

  final int poolDeltaCents;
  final int accountDeltaCents;
  final int claimDeltaCents;
  final int debtDeltaCents;
  final int economicIncomeCents;
  final int economicExpenseCents;

  /// 普通资金账户之间转移的总额；特殊账户结算也先经过这一层物理记录。
  final int transferInCents;
  final int transferOutCents;

  int get _availableIn {
    final positivePool = poolDeltaCents > 0 ? poolDeltaCents : 0;
    return transferInCents > positivePool ? transferInCents : positivePool;
  }

  int get _availableOut {
    final negativePool = poolDeltaCents < 0 ? -poolDeltaCents : 0;
    return transferOutCents > negativePool ? transferOutCents : negativePool;
  }

  int get claimCollectionInCents =>
      _min(_availableIn, claimDeltaCents < 0 ? -claimDeltaCents : 0);

  int get claimLendingOutCents =>
      _min(_availableOut, claimDeltaCents > 0 ? claimDeltaCents : 0);

  int get debtBorrowingInCents =>
      _min(_availableIn, debtDeltaCents > 0 ? debtDeltaCents : 0);

  int get debtSettlementOutCents =>
      _min(_availableOut, debtDeltaCents < 0 ? -debtDeltaCents : 0);

  int get internalTransferInCents => _nonNegative(
    transferInCents - claimCollectionInCents - debtBorrowingInCents,
  );

  int get internalTransferOutCents => _nonNegative(
    transferOutCents - claimLendingOutCents - debtSettlementOutCents,
  );

  int get cashIncomeCents {
    final remaining = _nonNegative(
      _availableIn -
          claimCollectionInCents -
          debtBorrowingInCents -
          internalTransferInCents,
    );
    return _min(remaining, economicIncomeCents);
  }

  int get cashExpenseCents {
    final remaining = _nonNegative(
      _availableOut -
          claimLendingOutCents -
          debtSettlementOutCents -
          internalTransferOutCents,
    );
    return _min(remaining, economicExpenseCents);
  }

  int incomeUnder(StatsBasis basis) => switch (basis) {
    StatsBasis.economic => economicIncomeCents,
    StatsBasis.cashFlow => cashIncomeCents,
  };

  int expenseUnder(StatsBasis basis) => switch (basis) {
    StatsBasis.economic => economicExpenseCents,
    StatsBasis.cashFlow => cashExpenseCents,
  };
}

int _min(int left, int right) => left < right ? left : right;

int _nonNegative(int value) => value < 0 ? 0 : value;

/// 资金池现金视角的输出。结算和内部转移单列，不混入普通消费收支。
final class PoolCashFlow {
  const PoolCashFlow({
    this.incomeCents = 0,
    this.consumptionExpenseCents = 0,
    this.debtSettlementOutCents = 0,
    this.claimCollectionInCents = 0,
    this.claimLendingOutCents = 0,
    this.debtBorrowingInCents = 0,
    this.internalTransferInCents = 0,
    this.internalTransferOutCents = 0,
  });

  factory PoolCashFlow.fromEffects(TxnEffects effects) => PoolCashFlow(
    incomeCents: effects.cashIncomeCents,
    consumptionExpenseCents: effects.cashExpenseCents,
    debtSettlementOutCents: effects.debtSettlementOutCents,
    claimCollectionInCents: effects.claimCollectionInCents,
    claimLendingOutCents: effects.claimLendingOutCents,
    debtBorrowingInCents: effects.debtBorrowingInCents,
    internalTransferInCents: effects.internalTransferInCents,
    internalTransferOutCents: effects.internalTransferOutCents,
  );

  static const zero = PoolCashFlow();

  final int incomeCents;
  final int consumptionExpenseCents;
  final int debtSettlementOutCents;
  final int claimCollectionInCents;
  final int claimLendingOutCents;
  final int debtBorrowingInCents;
  final int internalTransferInCents;
  final int internalTransferOutCents;

  int get totalInCents =>
      incomeCents +
      claimCollectionInCents +
      debtBorrowingInCents +
      internalTransferInCents;

  int get totalOutCents =>
      consumptionExpenseCents +
      debtSettlementOutCents +
      claimLendingOutCents +
      internalTransferOutCents;

  int get netCents => totalInCents - totalOutCents;

  PoolCashFlow operator +(PoolCashFlow other) => PoolCashFlow(
    incomeCents: incomeCents + other.incomeCents,
    consumptionExpenseCents:
        consumptionExpenseCents + other.consumptionExpenseCents,
    debtSettlementOutCents:
        debtSettlementOutCents + other.debtSettlementOutCents,
    claimCollectionInCents:
        claimCollectionInCents + other.claimCollectionInCents,
    claimLendingOutCents: claimLendingOutCents + other.claimLendingOutCents,
    debtBorrowingInCents: debtBorrowingInCents + other.debtBorrowingInCents,
    internalTransferInCents:
        internalTransferInCents + other.internalTransferInCents,
    internalTransferOutCents:
        internalTransferOutCents + other.internalTransferOutCents,
  );
}
