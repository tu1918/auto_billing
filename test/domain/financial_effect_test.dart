import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';

final at = DateTime(2026, 11, 22, 12);

Txn txn({
  required int amountCents,
  required FlowKind flow,
  Direction direction = Direction.outflow,
  int personalExpenseCents = 0,
  AdvanceRole advanceRole = AdvanceRole.none,
  int advanceSettledCents = 0,
  bool affectsBalance = true,
}) => Txn(
  id: 'txn:test',
  accountId: 'acct:零钱',
  occurredAt: at,
  amountCents: amountCents,
  direction: direction,
  counterparty: '测试',
  description: '测试',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: '',
  rowIndex: 0,
  personalExpenseCents: personalExpenseCents,
  advanceRole: advanceRole,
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

  test('FE-03 垫付经济实质按个人承担额，现金口径按实际流出', () {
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
    expect(effects.cashExpenseCents, 10000);
  });

  test('FE-04 收回垫付只把溢余算经济收入', () {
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
    expect(effects.cashIncomeCents, 6000);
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
    expect(effects.cashExpenseCents, 680000);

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
}
