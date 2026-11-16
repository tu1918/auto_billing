import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/wechat_csv.dart';

String fixture() => File('test/fixtures/wechat_sample.csv').readAsStringSync();

void main() {
  test('W-01 跳过前言、定位表头、坏行计数', () {
    final result = parseWechatCsv(fixture());
    expect(result.drafts, hasLength(4));
    expect(result.issues, hasLength(1));
  });

  test('W-02 首行字段映射', () {
    final draft = parseWechatCsv(fixture()).drafts.first;
    expect(draft.amountCents, 1200);
    expect(draft.accountHint, '零钱');
    expect(draft.counterparty, '某某便利店');
    expect(draft.externalId, '4200001234567890');
    expect(draft.categoryHint, '商户消费');
    expect(draft.direction, Direction.outflow);
    expect(draft.rowIndex, 14);
    expect(draft.occurredAt, DateTime(2026, 11, 5, 12));
  });

  test('W-03 银行卡支付的账户提示', () {
    final draft = parseWechatCsv(fixture()).drafts[1];
    expect(draft.accountHint, '招商银行储蓄卡(1234)');
    expect(draft.amountCents, 8850);
  });

  test('W-04 退款行保留为证据', () {
    final drafts = parseWechatCsv(fixture()).drafts;
    expect(drafts.any((d) => d.status == TxnStatus.refunded), isTrue);
  });

  test('W-05 坏行给出文件行号与字段', () {
    final issue = parseWechatCsv(fixture()).issues.single;
    expect(issue.rowIndex, 18);
    expect(issue.field, '金额(元)');
  });

  test('W-06 缺列时抛格式异常并列出缺失列', () {
    final broken = fixture().replaceFirst('交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注',
        '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,商户单号,备注');
    expect(
      () => parseWechatCsv(broken),
      throwsA(isA<ParseFormatException>()
          .having((e) => e.missingColumns, 'missingColumns', contains('交易单号'))),
    );
  });

  test('W-07 中性交易按转账双腿处理，不产生坏行', () {
    const csv = '''
交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
2026-11-06 12:00:00,零钱提现,工商银行(5590),/,/,200.00,工商银行储蓄卡(5590),提现已到账,ORDER1,,
''';
    final result = parseWechatCsv(csv);

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(2));
    final from = result.drafts[0];
    final to = result.drafts[1];
    expect(from.accountHint, '零钱');
    expect(from.direction, Direction.outflow);
    expect(from.amountCents, 20000);
    expect(from.flowHint, FlowHint.transfer);
    expect(from.rowIndex, 2);
    expect(to.accountHint, '工商银行储蓄卡(5590)');
    expect(to.direction, Direction.inflow);
    expect(to.amountCents, 20000);
    expect(to.flowHint, FlowHint.transfer);
    expect(to.rowIndex, 1000002);
    expect(from.externalId, to.externalId);
  });

  test('W-08 充值的中性交易方向相反', () {
    const csv = '''
交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
2026-11-06 12:00:00,充值,工商银行(5590),/,/,200.00,工商银行储蓄卡(5590),已到账,ORDER2,,
''';
    final result = parseWechatCsv(csv);

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(2));
    expect(result.drafts[0].accountHint, '工商银行储蓄卡(5590)');
    expect(result.drafts[0].direction, Direction.outflow);
    expect(result.drafts[1].accountHint, '零钱');
    expect(result.drafts[1].direction, Direction.inflow);
  });
}
