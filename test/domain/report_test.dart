import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/report.dart';

final now = DateTime(2026, 11, 8, 12);

TxnDraft draft({
  required DateTime at,
  required int amount,
  Direction direction = Direction.outflow,
  String account = '零钱',
  String counterparty = '',
  String description = '',
  int row = 1,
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
          counterparty: '便利店',
          description: '矿泉水',
          row: 1,
        ),
        draft(
          at: DateTime(2026, 11, 5, 13),
          amount: 8850,
          account: '招商银行储蓄卡(1234)',
          counterparty: '超市',
          description: '水果',
          row: 2,
        ),
        draft(
          at: DateTime(2026, 11, 6, 9),
          amount: 20000,
          direction: Direction.inflow,
          counterparty: '张三',
          description: '转账',
          row: 3,
        ),
        draft(
          at: DateTime(2026, 10, 1, 10),
          amount: 1000,
          counterparty: '旧账单',
          description: '测试',
          row: 4,
        ),
        draft(
          at: DateTime(2026, 9, 15, 10),
          amount: 500,
          counterparty: '旧账单',
          description: '测试',
          row: 5,
        ),
      ],
      issues: const [],
    ),
    TransferAdded(
      id: 't1',
      deviceId: 'dev',
      recordedAt: now,
      fromAccountHint: '零钱',
      toAccountHint: '招商银行储蓄卡',
      amountCents: 5000,
      occurredAt: DateTime(2026, 11, 7, 10),
    ),
    TxnAdded(
      id: 'x1',
      deviceId: 'dev',
      recordedAt: now,
      accountHint: '零钱',
      occurredAt: DateTime(2026, 11, 8, 10),
      amountCents: 3000,
      direction: Direction.outflow,
      flow: FlowKind.excluded,
      counterparty: '不计收支',
      description: '退款',
    ),
  ]),
);

void main() {
  test('RP-01 月报表只统计收入与支出，转移与不计收支不进合计', () {
    final view = sampleView();
    final report = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 11), ReportPeriodUnit.month),
    );

    expect(report.incomeCents, 20000);
    expect(report.expenseCents, 10050);
    expect(report.balanceCents, 9950);
    expect(report.txnCount, 3);
    expect(report.yieldCents, 0);
    expect(
      report.categoryShares.fold<int>(0, (sum, item) => sum + item.cents),
      report.expenseCents,
    );
    expect(
      report.accountShares.fold<int>(0, (sum, item) => sum + item.cents),
      report.expenseCents,
    );
    expect(report.categoryShares.first.label, isNotEmpty);
    expect(report.accountShares.first.name, '招商银行储蓄卡(1234)');
  });

  test('RP-02 季度与年覆盖同一批流水', () {
    final view = sampleView();
    final quarter = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 11), ReportPeriodUnit.quarter),
    );
    expect(quarter.incomeCents, 20000);
    expect(quarter.expenseCents, 11050);
    expect(quarter.period.start, DateTime(2026, 10, 1));
    expect(quarter.period.end, DateTime(2027, 1, 1));

    final year = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 11), ReportPeriodUnit.year),
    );
    expect(year.incomeCents, 20000);
    expect(year.expenseCents, 11550);
    expect(year.period.start, DateTime(2026, 1, 1));
  });

  test('RP-03 趋势按所选周期的前 N 个周期排列', () {
    final view = sampleView();
    final report = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 11), ReportPeriodUnit.month),
      trendPoints: 3,
    );
    expect(report.trend, hasLength(3));
    expect(report.trend[0].period.start, DateTime(2026, 9, 1));
    expect(report.trend[0].expenseCents, 500);
    expect(report.trend[1].expenseCents, 1000);
    expect(report.trend[2].period.start, DateTime(2026, 11, 1));
    expect(report.trend[2].incomeCents, 20000);
    expect(report.trend[2].expenseCents, 10050);
  });

  test('RP-03b 长区间趋势以区间末期为锚点往回收', () {
    final view = sampleView();
    final report = buildLedgerReport(
      view,
      ReportPeriod(
        unit: ReportPeriodUnit.month,
        start: DateTime(2026, 8, 1),
        end: DateTime(2026, 12, 1),
      ),
      trendPoints: 3,
    );
    expect(report.trend, hasLength(3));
    expect(report.trend.first.period.start, DateTime(2026, 9, 1));
    expect(report.trend.last.period.start, DateTime(2026, 11, 1));
  });

  test('RP-04 周期跨年移位与边界', () {
    final december = ReportPeriod.covering(
      DateTime(2026, 12),
      ReportPeriodUnit.month,
    );
    final next = december.shifted(1);
    expect(next.start, DateTime(2027, 1, 1));
    expect(next.end, DateTime(2027, 2, 1));
    expect(december.contains(DateTime(2026, 12, 31, 23, 59)), isTrue);
    expect(december.contains(DateTime(2027, 1, 1)), isFalse);

    final q4 = ReportPeriod.covering(
      DateTime(2026, 12),
      ReportPeriodUnit.quarter,
    );
    expect(q4.start, DateTime(2026, 10, 1));
    expect(q4.shifted(1).start, DateTime(2027, 1, 1));
    expect(
      ReportPeriod.covering(DateTime(2027, 2), ReportPeriodUnit.quarter).start,
      DateTime(2027, 1, 1),
    );
  });

  test('RP-05 日报按自然日，周报按周一到周日', () {
    final day = ReportPeriod.covering(
      DateTime(2026, 11, 10, 18, 30),
      ReportPeriodUnit.day,
    );
    expect(day.start, DateTime(2026, 11, 10));
    expect(day.end, DateTime(2026, 11, 11));
    expect(day.shifted(-1).start, DateTime(2026, 11, 9));

    final week = ReportPeriod.covering(
      DateTime(2026, 11, 10, 18, 30),
      ReportPeriodUnit.week,
    );
    expect(week.start, DateTime(2026, 11, 9));
    expect(week.end, DateTime(2026, 11, 16));
    expect(week.contains(DateTime(2026, 11, 15, 23, 59)), isTrue);
    expect(week.contains(DateTime(2026, 11, 16)), isFalse);
    expect(week.shifted(-1).start, DateTime(2026, 11, 2));
  });

  test('RP-06 收入也按类目汇总并对齐收入合计', () {
    final view = sampleView();
    final report = buildLedgerReport(
      view,
      ReportPeriod.covering(DateTime(2026, 11), ReportPeriodUnit.month),
    );
    expect(report.incomeCategoryShares, isNotEmpty);
    expect(
      report.incomeCategoryShares.fold<int>(0, (sum, item) => sum + item.cents),
      report.incomeCents,
    );
    expect(report.incomeCategoryShares.first.cents, report.incomeCents);
  });
}
