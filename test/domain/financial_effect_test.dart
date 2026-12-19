import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';

final at = DateTime(2026, 11, 22, 12);

Txn txn({
  required int amountCents,
  required FlowKind flow,
  Direction direction = Direction.outflow,
  String accountId = 'acct:零钱',
  String? groupId,
  AccountKind accountKind = AccountKind.funds,
  int personalExpenseCents = 0,
  AdvanceRole advanceRole = AdvanceRole.none,
  AdvanceKind? advanceKind,
  int advanceSettledCents = 0,
  bool affectsBalance = true,
}) => Txn(
  id: 'txn:test',
  accountId: accountId,
  occurredAt: at,
  amountCents: amountCents,
  direction: direction,
  counterparty: '测试',
  description: '测试',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: groupId,
  rawId: '',
  rowIndex: 0,
  accountKind: accountKind,
  personalExpenseCents: personalExpenseCents,
  advanceRole: advanceRole,
  advanceKind: advanceKind,
  advanceSettledCents: advanceSettledCents,
  affectsBalance: affectsBalance,
);

void main() {
  test('FE-01 普通支出同时产生账户和统计效果', () {
    final effects = txnEffectsOf(
      txn(amountCents: 1200, flow: FlowKind.expense),
    );
    expect(effects.accountDeltaCents, -1200);
    expect(effects.economicExpenseCents, 1200);
    expect(effects.cashExpenseCents, 1200);
  });

  test('FE-02 资金转移只改变账户，不计个人收支', () {
    final effects = txnEffectsOf(
      txn(amountCents: 5000, flow: FlowKind.transfer),
    );
    expect(effects.accountDeltaCents, -5000);
    expect(effects.economicExpenseCents, 0);
    expect(effects.cashExpenseCents, 0);
  });

  test('FE-03 垫付只形成待收，不冒充资金池消费支出', () {
    final effects = txnEffectsOf(
      txn(
        amountCents: 10000,
        flow: FlowKind.expense,
        personalExpenseCents: 4000,
        advanceRole: AdvanceRole.origin,
      ),
    );
    expect(effects.accountDeltaCents, -10000);
    expect(effects.economicExpenseCents, 4000);
    expect(effects.cashExpenseCents, 0);
    expect(effects.claimLendingOutCents, 10000);
  });

  test('FE-04 收回垫付本金单列，只把溢余算收入', () {
    final effects = txnEffectsOf(
      txn(
        amountCents: 6000,
        flow: FlowKind.income,
        direction: Direction.inflow,
        advanceRole: AdvanceRole.settlement,
        advanceSettledCents: 6000,
      ),
    );
    expect(effects.accountDeltaCents, 6000);
    expect(effects.economicIncomeCents, 0);
    expect(effects.cashIncomeCents, 0);
    expect(effects.claimCollectionInCents, 6000);
  });

  test('FE-06 还款流水只把利息算支出，冲本金不进支出', () {
    // 月供 6800，每期本金 3800：支出只有利息 3000，现金流按整笔 6800。
    final effects = txnEffectsOf(
      txn(
        amountCents: 680000,
        flow: FlowKind.expense,
        advanceRole: AdvanceRole.settlement,
        advanceSettledCents: 380000,
      ),
    );
    expect(effects.accountDeltaCents, -680000);
    expect(effects.economicExpenseCents, 300000);
    expect(effects.cashExpenseCents, 300000);
    expect(effects.debtSettlementOutCents, 380000);

    // 整笔都是本金（免息分期）时支出为 0，与「还款不计支出」一致。
    final interestFree = txnEffectsOf(
      txn(
        amountCents: 500000,
        flow: FlowKind.expense,
        advanceRole: AdvanceRole.settlement,
        advanceSettledCents: 500000,
      ),
    );
    expect(interestFree.economicExpenseCents, 0);
  });

  test('FE-05 不计入且不影响余额的备忘记录没有任何效果', () {
    final effects = txnEffectsOf(
      txn(amountCents: 3000, flow: FlowKind.excluded, affectsBalance: false),
    );
    expect(effects.accountDeltaCents, 0);
    expect(effects.economicExpenseCents, 0);
    expect(effects.cashExpenseCents, 0);
  });

  test('FE-07 负债账户消费不构成资金池现金支出', () {
    final month = DateTime(2026, 11);
    final view = LedgerView(
      accounts: const [
        Account(
          id: 'acct:花呗',
          displayName: '花呗',
          type: AccountType.huabei,
          claimed: true,
          openingBalanceCents: 0,
          countsAsAsset: false,
        ),
      ],
      txns: [
        Txn(
          id: 'txn:huabei',
          accountId: 'acct:花呗',
          occurredAt: at,
          amountCents: 10000,
          direction: Direction.outflow,
          counterparty: '便利店',
          description: '日用品',
          externalId: null,
          status: TxnStatus.ok,
          flow: FlowKind.expense,
          sources: const {TxnSource.manual},
          groupId: null,
          rawId: '',
          rowIndex: 0,
        ),
      ],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {'acct:花呗': -10000},
      netInvestedCents: const {},
    );

    expect(view.expenseCents(month), 10000);
    expect(view.expenseCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.liabilitiesCents, 10000);
    expect(view.fundsBalanceCents, 0);
    expect(view.debtBalanceCents, 10000);
    expect(view.netWorthCents, -10000);
    final special = view.specialAccounts.single;
    expect(special.id, 'acct:花呗');
    expect(special.kind, AccountKind.debt);
    expect(special.balanceCents, 10000);
  });

  test('FE-08 还款只确认一次资金池流出并归入债务结算', () {
    final month = DateTime(2026, 11);
    final view = LedgerView(
      accounts: const [
        Account(
          id: 'acct:零钱',
          displayName: '零钱',
          type: AccountType.wechatWallet,
          claimed: true,
          openingBalanceCents: 0,
          countsAsAsset: true,
        ),
        Account(
          id: 'acct:花呗',
          displayName: '花呗',
          type: AccountType.huabei,
          claimed: true,
          openingBalanceCents: 0,
          countsAsAsset: false,
        ),
      ],
      txns: [
        Txn(
          id: 'txn:repay-cash',
          accountId: 'acct:零钱',
          occurredAt: at,
          amountCents: 10000,
          direction: Direction.outflow,
          counterparty: '花呗',
          description: '还花呗',
          externalId: null,
          status: TxnStatus.ok,
          flow: FlowKind.transfer,
          sources: const {TxnSource.manual},
          groupId: 'repay',
          rawId: '',
          rowIndex: 0,
        ),
        Txn(
          id: 'txn:repay-debt',
          accountId: 'acct:花呗',
          occurredAt: at,
          amountCents: 10000,
          direction: Direction.inflow,
          counterparty: '零钱',
          description: '还花呗',
          externalId: null,
          status: TxnStatus.ok,
          flow: FlowKind.transfer,
          sources: const {TxnSource.manual},
          groupId: 'repay',
          rawId: '',
          rowIndex: 1,
        ),
      ],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {'acct:零钱': -10000, 'acct:花呗': 0},
      netInvestedCents: const {},
    );

    final flow = view.poolCashFlow(month);
    expect(flow.consumptionExpenseCents, 0);
    expect(flow.incomeCents, 0);
    expect(flow.debtSettlementOutCents, 10000);
    expect(view.assetsCents, -10000);
    expect(view.liabilitiesCents, 0);
  });

  test('FE-09 流水携带账户位置，单条投影不再把负债消费算作现金', () {
    final effects = txn(
      amountCents: 10000,
      flow: FlowKind.expense,
      accountKind: AccountKind.debt,
    ).effects;

    expect(effects.poolDeltaCents, 0);
    expect(effects.debtDeltaCents, 10000);
    expect(effects.economicExpenseCents, 10000);
    expect(effects.cashExpenseCents, 0);
  });

  test('FE-10 对外借入同时增加资金和负债，不冒充现金收入', () {
    final effects = txnEffectsOf(
      txn(
        amountCents: 100000,
        flow: FlowKind.income,
        direction: Direction.inflow,
        advanceRole: AdvanceRole.origin,
        advanceKind: AdvanceKind.debt,
      ),
    );

    expect(effects.poolDeltaCents, 100000);
    expect(effects.debtDeltaCents, 100000);
    expect(effects.economicIncomeCents, 0);
    expect(effects.cashIncomeCents, 0);
    expect(effects.debtBorrowingInCents, 100000);
  });
}
