import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';

final _at = DateTime(2026, 12, 5, 12);

Txn _txn({
  required String id,
  required AccountKind kind,
  required int amountCents,
  required Direction direction,
  required FlowKind flow,
  AdvanceRole advanceRole = AdvanceRole.none,
  AdvanceKind? advanceKind,
  int advanceSettledCents = 0,
  int personalExpenseCents = 0,
  String? groupId,
}) => Txn(
  id: id,
  accountId: 'acct:test',
  accountKind: kind,
  occurredAt: _at,
  amountCents: amountCents,
  direction: direction,
  counterparty: '',
  description: '',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: groupId,
  rawId: '',
  rowIndex: 0,
  advanceRole: advanceRole,
  advanceKind: advanceKind,
  advanceSettledCents: advanceSettledCents,
  personalExpenseCents: personalExpenseCents,
);

final _plainExpense = _txn(
  id: 'plain-expense',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.outflow,
  flow: FlowKind.expense,
);

final _plainIncome = _txn(
  id: 'plain-income',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.inflow,
  flow: FlowKind.income,
);

final _fundsTransferOut = _txn(
  id: 'transfer-out',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.outflow,
  flow: FlowKind.transfer,
  groupId: 'g-transfer',
);

final _fundsTransferIn = _txn(
  id: 'transfer-in',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.inflow,
  flow: FlowKind.transfer,
  groupId: 'g-transfer',
);

final _creditExpense = _txn(
  id: 'credit-expense',
  kind: AccountKind.debt,
  amountCents: 10000,
  direction: Direction.outflow,
  flow: FlowKind.expense,
);

final _creditRepayLeg = _txn(
  id: 'credit-repay',
  kind: AccountKind.debt,
  amountCents: 10000,
  direction: Direction.inflow,
  flow: FlowKind.transfer,
  groupId: 'g-repay',
);

final _repayFundsLeg = _txn(
  id: 'repay-funds',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.outflow,
  flow: FlowKind.transfer,
  groupId: 'g-repay',
);

final _advanceOrigin = _txn(
  id: 'advance-origin',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.outflow,
  flow: FlowKind.expense,
  advanceRole: AdvanceRole.origin,
  advanceKind: AdvanceKind.reimbursement,
);

final _advanceSettled = _txn(
  id: 'advance-settled',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.inflow,
  flow: FlowKind.income,
  advanceRole: AdvanceRole.settlement,
  advanceKind: AdvanceKind.reimbursement,
  advanceSettledCents: 10000,
);

final _advanceSettledWithSurplus = _txn(
  id: 'advance-settled-surplus',
  kind: AccountKind.funds,
  amountCents: 10500,
  direction: Direction.inflow,
  flow: FlowKind.income,
  advanceRole: AdvanceRole.settlement,
  advanceKind: AdvanceKind.reimbursement,
  advanceSettledCents: 10000,
);

final _borrowIn = _txn(
  id: 'borrow-in',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.inflow,
  flow: FlowKind.income,
  advanceRole: AdvanceRole.origin,
  advanceKind: AdvanceKind.debt,
);

final _borrowRepay = _txn(
  id: 'borrow-repay',
  kind: AccountKind.funds,
  amountCents: 10000,
  direction: Direction.outflow,
  flow: FlowKind.excluded,
  advanceRole: AdvanceRole.settlement,
  advanceKind: AdvanceKind.debt,
  advanceSettledCents: 10000,
);

/// 余额校准：flow=adjustment，不进收入支出，直接改余额。
final calibrationTxn = _txn(
  id: 'calibration',
  kind: AccountKind.funds,
  amountCents: 8000,
  direction: Direction.inflow,
  flow: FlowKind.adjustment,
);

/// 逐条流水都能成立的资金池恒等式样本。
final singleLegScenarios = <String, Txn>{
  '普通支出': _plainExpense,
  '普通收入': _plainIncome,
  '资金账户转出腿': _fundsTransferOut,
  '资金账户转入腿': _fundsTransferIn,
  '信用账户消费': _creditExpense,
  '信用账户还款腿': _creditRepayLeg,
  '外部垫付原始支出': _advanceOrigin,
  '垫付全额收回': _advanceSettled,
  '收回溢余': _advanceSettledWithSurplus,
  '借入本金到账': _borrowIn,
  '借入还款': _borrowRepay,
};

/// 以「完整业务」为单位成立的净资产恒等式样本。
final businessScenarios = <String, List<Txn>>{
  '普通支出': [_plainExpense],
  '普通收入': [_plainIncome],
  '账户间转账': [_fundsTransferOut, _fundsTransferIn],
  '信用卡消费': [_creditExpense],
  '信用卡还款': [_repayFundsLeg, _creditRepayLeg],
  '外部垫付原始支出': [_advanceOrigin],
  '垫付全额收回': [_advanceSettled],
  '收回溢余': [_advanceSettledWithSurplus],
  '借入本金': [_borrowIn],
  '借入还款': [_borrowRepay],
};

LedgerView sampleBalanceSheet({required int estimatedLossCents}) => LedgerView(
  accounts: const [
    Account(
      id: 'acct:cash',
      displayName: '现金',
      type: AccountType.wechatWallet,
      claimed: true,
      openingBalanceCents: 100000,
      countsAsAsset: true,
    ),
    Account(
      id: 'acct:card',
      displayName: '信用卡',
      type: AccountType.creditCard,
      claimed: true,
      openingBalanceCents: 20000,
      countsAsAsset: false,
    ),
  ],
  txns: const [],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: [
    Borrow(
      id: 'receivable',
      fromAccountId: 'acct:cash',
      toAccountId: null,
      amountCents: 30000,
      borrowedAt: _at,
      dueAt: null,
      reason: '借出',
      repaidCents: 0,
      externalParty: '小王',
      estimatedLossCents: estimatedLossCents,
    ),
    Borrow(
      id: 'payable',
      fromAccountId: null,
      toAccountId: null,
      amountCents: 10000,
      borrowedAt: _at,
      dueAt: null,
      reason: '借入',
      repaidCents: 0,
      advanceKind: AdvanceKind.debt,
      externalParty: '小李',
    ),
  ],
  balancesCents: const {'acct:cash': 100000, 'acct:card': 20000},
  netInvestedCents: const {},
);
