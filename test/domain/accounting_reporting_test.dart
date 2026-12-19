import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/report.dart';

final _now = DateTime(2026, 12, 1, 12);

void main() {
  test('AR-01 财务报表使用同一核算范围并纳入信用溢缴款和预计可收回金额', () {
    final view = LedgerView(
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
          borrowedAt: _now,
          dueAt: null,
          reason: '借出',
          repaidCents: 0,
          externalParty: '小王',
          estimatedLossCents: 5000,
        ),
        Borrow(
          id: 'payable',
          fromAccountId: null,
          toAccountId: null,
          amountCents: 10000,
          borrowedAt: _now,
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

    expect(view.creditBalanceAssetsCents, 20000);
    expect(view.receivablesCents, 30000);
    expect(view.receivableAllowanceCents, 5000);
    expect(view.recoverableReceivablesCents, 25000);
    expect(view.totalAssetsCents, 145000);
    expect(view.totalLiabilitiesCents, 10000);
    expect(view.netWorthCents, 135000);
    expect(
      view.totalAssetsCents - view.totalLiabilitiesCents,
      view.netWorthCents,
    );
  });

  test('AR-02 非现金损失进入确认期间的支出报表', () {
    final view = LedgerView(
      accounts: const [],
      txns: const [],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
      expenseAdjustments: [
        ExpenseAdjustment(
          id: 'writeoff:close',
          occurredAt: DateTime(2026, 12, 3, 12),
          amountCents: 4000,
          label: '垫付无法收回',
        ),
      ],
    );

    final report = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 12), ReportPeriodUnit.month),
    );

    expect(report.expenseCents, 4000);
    expect(report.txnCount, 1);
    expect(report.categoryShares.single.cents, 4000);
    expect(report.categoryShares.single.label, '未分类');
  });

  test('AR-03 退款作为退款期间的负支出，而不是删除原期间消费', () {
    Txn txn({
      required String id,
      required DateTime at,
      required Direction direction,
      required TxnStatus status,
    }) => Txn(
      id: id,
      accountId: 'acct:cash',
      occurredAt: at,
      amountCents: 1598,
      direction: direction,
      counterparty: '高德顺风车',
      description: status == TxnStatus.refunded ? '退款' : '打车',
      externalId: id,
      status: status,
      flow: FlowKind.expense,
      sources: const {TxnSource.csv},
      groupId: null,
      rawId: '',
      rowIndex: 0,
    );

    final view = LedgerView(
      accounts: const [],
      txns: [
        txn(
          id: 'buy',
          at: DateTime(2026, 11, 5),
          direction: Direction.outflow,
          status: TxnStatus.ok,
        ),
        txn(
          id: 'refund',
          at: DateTime(2026, 12, 3),
          direction: Direction.inflow,
          status: TxnStatus.refunded,
        ),
      ],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
    );

    final november = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 11), ReportPeriodUnit.month),
    );
    final december = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 12), ReportPeriodUnit.month),
    );

    expect(november.expenseCents, 1598);
    expect(december.expenseCents, -1598);
    expect(december.categoryShares.single.cents, -1598);
  });
}
