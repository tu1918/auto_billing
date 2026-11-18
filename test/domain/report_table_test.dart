import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/report_table.dart';

final now = DateTime(2026, 11, 10, 12);

TxnDraft draft({
  required DateTime at,
  required int amount,
  required Direction direction,
  required String account,
  required int row,
  String counterparty = '',
  String description = '',
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
);

LedgerView sampleView() => derive(
  fold([
    RawCaptured(
      id: 'r1',
      deviceId: 'dev',
      recordedAt: now,
      source: CaptureKind.bankSms,
      payload: '短信',
      occurredAt: now,
      meta: const {},
    ),
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 5, 12),
          amount: 1200,
          direction: Direction.outflow,
          account: '零钱',
          counterparty: '便利店',
          description: '矿泉水',
          row: 1,
        ),
        draft(
          at: DateTime(2026, 11, 6, 9),
          amount: 20000,
          direction: Direction.inflow,
          account: '零钱',
          counterparty: '张三',
          description: '转账',
          row: 2,
        ),
        draft(
          at: DateTime(2026, 10, 1, 10),
          amount: 5000,
          direction: Direction.outflow,
          account: '招商银行储蓄卡(1234)',
          counterparty: '超市',
          description: '水果',
          row: 3,
        ),
      ],
      issues: const [],
    ),
    TxnAdded(
      id: 'm1',
      deviceId: 'dev',
      recordedAt: now,
      accountHint: '零钱',
      occurredAt: DateTime(2026, 11, 7, 10),
      amountCents: 3000,
      direction: Direction.outflow,
      flow: FlowKind.expense,
      counterparty: '咖啡店',
      description: '拿铁',
      categoryId: 'cat:expense.food.drinks',
    ),
    TxnAdded(
      id: 'm2',
      deviceId: 'dev',
      recordedAt: now,
      accountHint: '零钱',
      occurredAt: DateTime(2026, 11, 8, 10),
      amountCents: 800,
      direction: Direction.outflow,
      flow: FlowKind.excluded,
      counterparty: '不计收支',
      description: '退款',
    ),
    TransferAdded(
      id: 't1',
      deviceId: 'dev',
      recordedAt: now,
      fromAccountHint: '零钱',
      toAccountHint: '招商银行储蓄卡',
      amountCents: 4000,
      occurredAt: DateTime(2026, 11, 9, 10),
    ),
  ]),
);

ReportTableFilter range(DateTime start, DateTime end) =>
    ReportTableFilter(start: start, end: end);

void main() {
  test('RT-01 日期、收支与类目筛选可组合', () {
    final view = sampleView();
    final november = range(DateTime(2026, 11, 1), DateTime(2026, 12, 1));
    final expenses = reportTableTxns(
      view,
      november.copyWith(flow: ReportFlowFilter.expense),
    );
    expect(expenses, hasLength(2));
    expect(
      expenses.every((txn) => txn.flow == FlowKind.expense),
      isTrue,
    );

    final food = reportTableTxns(
      view,
      november.copyWith(
        flow: ReportFlowFilter.expense,
        categoryId: 'cat:expense.food',
      ),
    );
    expect(food, hasLength(1));
    expect(food.single.counterparty, '咖啡店');

    final excluded = reportTableTxns(
      view,
      november.copyWith(flow: ReportFlowFilter.excluded),
    );
    expect(excluded, hasLength(1));

    final transfer = reportTableTxns(
      view,
      november.copyWith(flow: ReportFlowFilter.transfer),
    );
    expect(transfer, hasLength(2));
  });

  test('RT-02 账户、来源与金额区间筛选', () {
    final view = sampleView();
    final range = ReportTableFilter(
      start: DateTime(2026, 11, 1),
      end: DateTime(2026, 12, 1),
    );
    final bankId = view.txns
        .firstWhere(
          (txn) => txn.occurredAt.month == 11 && txn.accountId.contains('招商'),
        )
        .accountId;
    final bank = reportTableTxns(view, range.copyWith(accountId: bankId));
    expect(bank, isNotEmpty);
    expect(bank.every((txn) => txn.accountId == bankId), isTrue);

    final sms = reportTableTxns(view, range.copyWith(source: TxnSource.sms));
    expect(sms, hasLength(2));
    expect(sms.every((txn) => txn.sources.contains(TxnSource.sms)), isTrue);

    final big = reportTableTxns(
      view,
      range.copyWith(minCents: 3000, maxCents: 5000),
    );
    expect(
      big.every((txn) => txn.amountCents == 3000 || txn.amountCents == 4000),
      isTrue,
    );
  });

  test('RT-03 未分类只命中计入收支且没有类目的流水', () {
    final view = sampleView();
    final rows = reportTableTxns(
      view,
      const ReportTableFilter(categoryId: uncategorizedFilterId),
    );
    expect(
      rows.every((txn) => txn.categoryId == null),
      isTrue,
    );
    expect(
      rows.every(
        (txn) =>
            txn.flow == FlowKind.expense ||
            txn.flow == FlowKind.income ||
            txn.flow == FlowKind.yieldIncome,
      ),
      isTrue,
    );
    expect(rows.any((txn) => txn.counterparty == '咖啡店'), isFalse);
  });

  test('RT-04 排序可按列升降，时间默认倒序', () {
    final view = sampleView();
    final byAmount = reportTableTxns(
      view,
      const ReportTableFilter(),
      sort: ReportColumn.amount,
      descending: true,
    );
    expect(byAmount.first.amountCents, 20000);
    expect(byAmount.last.amountCents, 800);

    final byTime = reportTableTxns(view, const ReportTableFilter());
    expect(byTime.first.occurredAt, DateTime(2026, 11, 9, 10));

    final byCategory = reportTableTxns(
      view,
      const ReportTableFilter(),
      sort: ReportColumn.category,
    );
    expect(byCategory.first.categoryId, isNotNull);
  });
}
