import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/forecast.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/time_window.dart';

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
            kind: PlanKind.expense,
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
            kind: PlanKind.expense,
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
            kind: PlanKind.income,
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
            kind: PlanKind.expense,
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

  AccountClaimed claim(String id, String accountId, AccountType type, int cents) =>
      AccountClaimed(
        id: id,
        deviceId: 'dev',
        recordedAt: now,
        accountId: accountId,
        name: accountId.replaceFirst('acct:', ''),
        type: type,
        openingBalanceCents: cents,
      );

  test('FC-05 转移两条腿都落账户，不进收支合计', () {
    final ledger = derive(
      fold([
        claim('c1', 'acct:零钱', AccountType.wechatWallet, 1000000),
        claim('c2', 'acct:基金', AccountType.investment, 0),
      ]),
    );
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'invest',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'invest',
            kind: PlanKind.transfer,
            title: '定投',
            fromAccountId: 'acct:零钱',
            toAccountId: 'acct:基金',
            amount: AmountPolicy.fixed(200000),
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
    expect(forecast.expectedTransferCents, 200000);
    expect(forecast.expectedExpenseCents, 0);
    expect(forecast.expectedIncomeCents, 0);
    final balances = {
      for (final account in forecast.accounts) account.accountId: account,
    };
    expect(balances['acct:零钱']!.endingBalanceCents, 800000);
    expect(balances['acct:零钱']!.minimumBalanceCents, 800000);
    expect(balances['acct:基金']!.endingBalanceCents, 200000);
    // 基金只入不出，最低余额仍是期初 0。
    expect(balances['acct:基金']!.minimumBalanceCents, 0);
  });

  test('FC-06 应收到账：本金不进收入，利息进收入', () {
    final ledger = derive(
      fold([claim('c1', 'acct:零钱', AccountType.wechatWallet, 0)]),
    );
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'friend',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'friend',
            kind: PlanKind.receivable,
            title: '朋友还我',
            accountId: 'acct:零钱',
            advanceId: 'borrow:friend',
            principalCents: 480000,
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
    expect(forecast.expectedRepaymentCents, 480000);
    expect(forecast.expectedIncomeCents, 20000);
    expect(forecast.accounts.single.endingBalanceCents, 500000);
  });

  test('FC-07 应付月供：本金不进支出，利息进支出，整笔扣账户', () {
    final ledger = derive(
      fold([claim('c1', 'acct:银行卡', AccountType.bankCard, 100000)]),
    );
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'mortgage',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'mortgage',
            kind: PlanKind.payable,
            title: '房贷',
            accountId: 'acct:银行卡',
            advanceId: 'borrow:mortgage',
            principalCents: 380000,
            amount: AmountPolicy.fixed(680000),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            expectedAt: DateTime(2026, 12, 15),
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
    expect(forecast.expectedRepaymentCents, 380000);
    expect(forecast.expectedExpenseCents, 300000);
    expect(forecast.accounts.single.endingBalanceCents, -580000);
    expect(forecast.accounts.single.minimumBalanceCents, -580000);
  });

  test('FC-08 带范围的期次按保守落点：流出首日、流入末日', () {
    final ledger = derive(
      fold([
        claim('c1', 'acct:零钱', AccountType.wechatWallet, 1000000),
        claim('c2', 'acct:基金', AccountType.investment, 0),
      ]),
    );
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'invest',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'invest',
            kind: PlanKind.transfer,
            title: '定投',
            fromAccountId: 'acct:零钱',
            toAccountId: 'acct:基金',
            amount: AmountPolicy.fixed(500000),
            timingCertainty: TimingCertainty.likely,
            commitment: CommitmentKind.committed,
            expectedWindow: TimeWindow(
              DateTime(2026, 12, 10),
              DateTime(2026, 12, 16),
            ),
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
    final balances = {
      for (final account in forecast.accounts) account.accountId: account,
    };
    // 转出按首日扣：最低余额在 12-10 达到。
    expect(balances['acct:零钱']!.minimumBalanceCents, 500000);
    // 转入按末日加：基金在 12-16 之前不动。
    expect(balances['acct:基金']!.endingBalanceCents, 500000);
    expect(forecast.expectedTransferCents, 500000);
  });

  test('FC-09 日期未定只统计收支，转移与归还的不进预测', () {
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'invest',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'invest',
            kind: PlanKind.transfer,
            title: '定投',
            fromAccountId: 'acct:零钱',
            toAccountId: 'acct:基金',
            amount: AmountPolicy.fixed(500000),
            timingCertainty: TimingCertainty.unknown,
            commitment: CommitmentKind.committed,
          ),
        ),
        FutureFlowAdded(
          id: 'friend',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'friend',
            kind: PlanKind.receivable,
            title: '朋友还我',
            accountId: 'acct:零钱',
            advanceId: 'borrow:friend',
            amount: AmountPolicy.fixed(300000),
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
    expect(forecast.expectedTransferCents, 0);
    expect(forecast.expectedRepaymentCents, 0);
    expect(forecast.unplacedIncomeCents, 0);
    expect(forecast.unplacedExpenseCents, 0);
    expect(forecast.accounts, isEmpty);
  });
  test('FC-10 逾期的期次在结清之前仍然进预测', () {
    final ledger = derive(
      fold([claim('c1', 'acct:零钱', AccountType.wechatWallet, 100000)]),
    );
    // 首日 11-10、范围到 11-16，今天是 11-22：已过末日、未结清 → 待确认。
    final planning = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'rent',
          deviceId: 'dev',
          recordedAt: DateTime(2026, 11, 1),
          spec: PlannedFlowSpec(
            id: 'rent',
            kind: PlanKind.expense,
            title: '房租',
            accountId: 'acct:零钱',
            amount: AmountPolicy.fixed(500000),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            expectedAt: DateTime(2026, 11, 10),
            expectedWindow: TimeWindow(
              DateTime(2026, 11, 10),
              DateTime(2026, 11, 17),
            ),
          ),
        ),
      ]),
      now: now,
    );
    expect(planning.flows.single.state, FutureFlowState.overdue);
    final forecast = deriveForecast(
      ledger: ledger,
      planning: planning,
      from: DateTime(2026, 11, 1),
      to: DateTime(2026, 12, 22),
    );
    expect(forecast.expectedExpenseCents, 500000);
    expect(forecast.accounts.single.minimumBalanceCents, -400000);
  });

}
