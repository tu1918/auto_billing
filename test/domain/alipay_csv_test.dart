import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/alipay_csv.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

String fixtureText() =>
    decodeCsvBytes(File('test/fixtures/alipay_gbk.csv').readAsBytesSync());

void main() {
  test('A-02 支出行的字段映射', () {
    final draft = parseAlipayCsv(fixtureText()).drafts[0];
    expect(draft.layer, PaymentLayer.payment);
    expect(draft.channel, 'alipay');
    expect(draft.accountHint, '余额宝');
    expect(draft.amountCents, 1200);
    expect(draft.externalId, '2026110522001');
    expect(draft.direction, Direction.outflow);
  });

  test('A-03 不计收支映射为转账提示而不是报错', () {
    final result = parseAlipayCsv(fixtureText());
    expect(result.issues, isEmpty);
    expect(result.drafts[1].flowHint, FlowHint.transfer);
    expect(result.drafts[1].accountHint, '账户余额');
  });

  test('A-04 收益标记为收益入账', () {
    final draft = parseAlipayCsv(fixtureText()).drafts[2];
    expect(draft.flowHint, FlowHint.yieldIncome);
    expect(draft.amountCents, 35);
  });
}
