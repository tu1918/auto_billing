import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/pouch_csv.dart';

const _sample = '''
----------------------------------------------------------------
支付宝小荷包名称：还款
支付宝小荷包账户ID：2088980111076416
收支明细对应的期间：自[2026年08月08日]至[2026年11月08日]
--------------------------具体收支明细--------------------------
订单号,交易时间,交易说明,备注,分摊人昵称,分摊人姓名,实际分摊金额,交易操作人昵称,交易操作人姓名,交易金额
O1,2026-11-07 13:31:44,转出到余额,,图,某人,-39.00,图,某人,-39.00
O2,2026-09-25 22:37:30,花呗主动还款-2026年10月账单,,图,某人,-500.00,图,某人,-500.00
O3,2026-09-25 22:35:54,转入,,图,某人,+450.00,图,某人,+450.00
O4,2026-09-25 22:35:20,转入,,图,某人,+89.00,图,某人,+89.00
''';

const _splitSample = '''
----------------------------------------------------------------
支付宝小荷包名称：生活费
支付宝小荷包账户ID：2088760208115851
收支明细对应的期间：自[2026年08月08日]至[2026年11月08日]
--------------------------具体收支明细--------------------------
订单号,交易时间,交易说明,备注,操作人昵称,操作人姓名,收入金额,支出金额
S1,2026-10-31 23:56:26,DeepSeek-API服务,,图,某人,,19.92
S2,2026-10-17 07:37:28,转入,,图,某人,200.00,
S3,2026-10-26 13:10:32,转出到银行卡,,图,某人,,100.00
''';

void main() {
  test('P-01 小荷包明细按名称归属账户，正负号决定方向', () {
    final result = parsePouchCsv(_sample);

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(4));
    final first = result.drafts[0];
    expect(first.accountHint, '支付宝小荷包(还款)');
    expect(first.occurredAt, DateTime(2026, 11, 7, 13, 31, 44));
    expect(first.amountCents, 3900);
    expect(first.direction, Direction.outflow);
    expect(first.externalId, 'O1');
    expect(first.flowHint, FlowHint.transfer);

    expect(result.drafts[2].direction, Direction.inflow);
    expect(result.drafts[2].amountCents, 45000);
  });

  test('P-02 缺少小荷包名称或表头时显式报格式错误', () {
    expect(
      () => parsePouchCsv('订单号,交易时间,交易说明,交易金额\nO1,2026-11-07,转入,+1.00'),
      throwsA(isA<ParseFormatException>()),
    );
    expect(
      () => parsePouchCsv('支付宝小荷包名称：还款\n没有表头'),
      throwsA(isA<ParseFormatException>()),
    );
  });

  test('P-03 坏金额产出 issue，不阻断其他行', () {
    final result = parsePouchCsv(
      _sample.replaceFirst('-39.00,图,某人,-39.00', '--,图,某人,--'),
    );

    expect(result.drafts, hasLength(3));
    expect(result.issues.single.field, '交易金额');
  });

  test('P-04 新版收入金额/支出金额两列也能解析', () {
    final result = parsePouchCsv(_splitSample);

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(3));

    final expense = result.drafts[0];
    expect(expense.accountHint, '支付宝小荷包(生活费)');
    expect(expense.direction, Direction.outflow);
    expect(expense.amountCents, 1992);

    final income = result.drafts[1];
    expect(income.direction, Direction.inflow);
    expect(income.amountCents, 20000);
    expect(income.flowHint, FlowHint.transfer);

    expect(result.drafts[2].direction, Direction.outflow);
    expect(result.drafts[2].amountCents, 10000);
    expect(result.drafts[2].flowHint, FlowHint.transfer);
  });

  test('P-05 新旧两种金额列都没有时显式报格式错误', () {
    expect(
      () => parsePouchCsv(
        '支付宝小荷包名称：还款\n'
        '订单号,交易时间,交易说明,备注\nO1,2026-11-07 13:31:44,转入,',
      ),
      throwsA(isA<ParseFormatException>()),
    );
  });
}
