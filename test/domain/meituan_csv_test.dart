import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/meituan_csv.dart';

String fixture() => File('test/fixtures/meituan_sample.csv').readAsStringSync();

void main() {
  test('M-01 实付金额优先，交易成功时间优先', () {
    final result = parseMeituanCsv(fixture());

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(4));

    final paid = result.drafts[0];
    expect(paid.layer, PaymentLayer.order);
    expect(paid.matchTime, DateTime(2026, 10, 1, 13, 39, 35));
    expect(paid.channel, 'meituan');
    expect(paid.amountCents, 3800);
    expect(paid.occurredAt, DateTime(2026, 10, 1, 13, 39, 47));
    expect(paid.accountHint, '支付宝支付');
    expect(paid.direction, Direction.outflow);
    expect(paid.counterparty, '睿朗宠物医院（马群店）');
    expect(paid.externalId, 'MT001');
    expect(paid.categoryHint, '支付');
  });

  test('M-02 退款是收入行，银行卡支付方式保留原样', () {
    final result = parseMeituanCsv(fixture());

    final refund = result.drafts[1];
    expect(refund.direction, Direction.inflow);
    expect(refund.amountCents, 4190);
    expect(refund.accountHint, '支付宝支付');
    expect(refund.flowHint, FlowHint.transfer);

    final bank = result.drafts[2];
    expect(bank.accountHint, '中国工商银行储蓄卡(5590)');
    expect(bank.direction, Direction.outflow);
    expect(bank.amountCents, 4190);
  });

  test('M-03 表头缺失时显式报格式错误', () {
    expect(
      () => parseMeituanCsv('交易创建时间,订单标题\n2026-10-01 13:39:35,测试'),
      throwsA(isA<ParseFormatException>()),
    );
  });
}
