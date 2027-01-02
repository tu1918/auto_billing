import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derive_pool_deficit.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

const _accountOff = DerivationConfig(accountTrackingEnabled: false);

TxnAdded _manual(
  String id,
  int amountCents,
  FlowKind flow,
  Direction direction,
  DateTime at, {
  String? accountHint,
}) => TxnAdded(
  id: id,
  deviceId: 'dev',
  recordedAt: at,
  accountHint: accountHint,
  occurredAt: at,
  amountCents: amountCents,
  direction: direction,
  flow: flow,
  counterparty: '',
  description: '',
);

void main() {
  test('账户追踪关闭时，无账户流水按同一个资金池计入现金收支', () {
    final at = DateTime(2026, 11, 10, 12);
    final evidence = fold([
      _manual('income', 500000, FlowKind.income, Direction.inflow, at),
      _manual('expense', 300000, FlowKind.expense, Direction.outflow, at),
    ]);
    final view = derive(evidence, _accountOff);
    final flow = view.poolCashFlow(DateTime(2026, 11));

    expect(view.txnsOf().every((txn) => txn.accountId == null), isTrue);
    expect(flow.incomeCents, 500000);
    expect(flow.consumptionExpenseCents, 300000);
  });

  test('账户追踪关闭时，上月支出大于收入按单一资金池的差额提示补回', () {
    final at = DateTime(2026, 11, 10, 12);
    final evidence = fold([
      _manual('income', 100000, FlowKind.income, Direction.inflow, at),
      _manual('expense', 300000, FlowKind.expense, Direction.outflow, at),
    ]);
    final view = derive(evidence, _accountOff);

    final pending = assessPoolDeficit(
      ledger: view,
      evidence: evidence,
      now: DateTime(2026, 12, 15, 12),
    );
    expect(pending, isNotNull);
    expect(pending!.inflowCents, 100000);
    expect(pending.outflowCents, 300000);
    expect(pending.deficitCents, 200000);
  });

  test('账户追踪关闭时，历史账户锁不改变单一资金池口径', () {
    final at = DateTime(2026, 11, 10, 12);
    final evidence = fold([
      _manual('locked', 1000, FlowKind.expense, Direction.outflow, at),
      FieldLocked(
        id: 'lock-account',
        deviceId: 'dev',
        recordedAt: at,
        txnId: 'manual:locked',
        field: 'accountId',
        value: 'acct:花呗',
      ),
      _manual('plain', 2000, FlowKind.expense, Direction.outflow, at),
    ]);
    final view = derive(evidence, _accountOff);

    expect(view.poolCashFlow(DateTime(2026, 11)).consumptionExpenseCents, 3000);
  });

  test('账户追踪开启时，花呗消费不计作资金池现金支出', () {
    final at = DateTime(2026, 11, 10, 12);
    final evidence = fold([
      AccountClaimed(
        id: 'claim-huabei',
        deviceId: 'dev',
        recordedAt: at,
        accountId: 'acct:花呗',
        name: '花呗',
        type: AccountType.huabei,
        openingBalanceCents: 0,
      ),
      _manual(
        'huabei-expense',
        100000,
        FlowKind.expense,
        Direction.outflow,
        at,
        accountHint: '花呗',
      ),
    ]);
    final view = derive(evidence);

    expect(view.poolCashFlow(DateTime(2026, 11)).consumptionExpenseCents, 0);
    expect(view.expenseCents(DateTime(2026, 11)), 100000);
  });
}
