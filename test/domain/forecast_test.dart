import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/forecast.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

final now = DateTime(2026, 11, 22, 12);

void main() {
  test('FC-01 预计支出不改变实际余额，只改变未来预测', () {
    final ledger = derive(
      fold([
        AccountClaimed(
          id: 'claim',
          deviceId: 'dev',
          recordedAt: now,
          accountId: 'acct:招商银行',
          name: '招商银行',
          type: AccountType.bankCard,
          openingBalanceCents: 1000000,
        ),
      ]),
    );
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'rent',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'rent',
            direction: PlanDirection.outflow,
            title: '房租',
            accountId: 'acct:招商银行',
            amount: AmountPolicy.fixed(500000),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            expectedAt: DateTime(2026, 12, 5),
          ),
        ),
      ]),
      now: now,
    );
    final forecast = deriveForecast(
      ledger: ledger,
      planning: planning,
      from: now,
      to: DateTime(2027, 1, 1),
    );
    expect(ledger.balancesCents['acct:招商银行'], 1000000);
    expect(forecast.expectedExpenseCents, 500000);
    expect(forecast.accounts.single.endingBalanceCents, 500000);
    expect(forecast.accounts.single.minimumBalanceCents, 500000);
  });

  test('FC-02 实际流水结算后移出预测并支持超额', () {
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'rent',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'rent',
            direction: PlanDirection.outflow,
            title: '房租',
            amount: AmountPolicy.fixed(500000),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            expectedAt: DateTime(2026, 12, 5),
          ),
        ),
        FutureFlowSettlementLinked(
          id: 'link',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'rent',
          txnId: 'txn:rent',
          amountCents: 520000,
        ),
      ]),
      now: now,
    );
    expect(planning.flows.single.settledCents, 520000);
    expect(planning.flows.single.state, FutureFlowState.settled);
  });

  test('FC-03 日期未知项只进入日期未定合计', () {
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'report',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'report',
            direction: PlanDirection.inflow,
            title: '报销',
            accountId: 'acct:零钱',
            amount: AmountPolicy.fixed(80000),
            timingCertainty: TimingCertainty.unknown,
            commitment: CommitmentKind.committed,
          ),
        ),
      ]),
      now: now,
    );
    final forecast = deriveForecast(
      ledger: LedgerView.empty(),
      planning: planning,
      from: now,
      to: DateTime(2026, 12, 22),
    );
    expect(forecast.expectedIncomeCents, 0);
    expect(forecast.unplacedIncomeCents, 80000);
    expect(forecast.accounts, isEmpty);
  });

  test('FC-04 部分结算只预测剩余金额', () {
    final ledger = derive(
      fold([
        AccountClaimed(
          id: 'claim',
          deviceId: 'dev',
          recordedAt: now,
          accountId: 'acct:零钱',
          name: '零钱',
          type: AccountType.wechatWallet,
          openingBalanceCents: 100000,
        ),
      ]),
    );
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'rent',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'rent',
            direction: PlanDirection.outflow,
            title: '房租',
            accountId: 'acct:零钱',
            amount: AmountPolicy.fixed(50000),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            expectedAt: DateTime(2026, 12, 5),
          ),
        ),
        FutureFlowSettlementLinked(
          id: 'link',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'rent',
          txnId: 'txn:rent',
          amountCents: 20000,
        ),
      ]),
      now: now,
    );
    final forecast = deriveForecast(
      ledger: ledger,
      planning: planning,
      from: now,
      to: DateTime(2027, 1, 1),
    );
    expect(planning.flows.single.state, FutureFlowState.partiallySettled);
    expect(forecast.expectedExpenseCents, 30000);
    expect(forecast.accounts.single.endingBalanceCents, 70000);
  });
}
