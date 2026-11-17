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

  test('A-05 不计收支按交易分类区分商户消费与内部转账', () {
    const header =
        '交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,';
    final text = [
      header,
      '2026-10-29 12:08:12,餐饮美食,南京麒麟创智生活服务有限公司,,公共服务平台餐厅,不计收支,15.00,支付宝小荷包(恋爱基金),交易成功,T1,M1,,',
      '2026-10-19 10:00:00,转账红包,支付宝余额,,支付宝小荷包-转出到余额,不计收支,100.00,支付宝小荷包(恋爱基金),交易成功,T2,M2,,',
      '2026-10-19 10:01:00,信用借还,花呗,,花呗主动还款-2026年10月账单,不计收支,500.00,工商银行储蓄卡(5590),交易成功,T3,M3,,',
      '2026-10-19 10:02:00,账户存取,中国工商银行,,提现-实时提现,不计收支,100.00,余额,交易成功,T4,M4,,',
      '2026-10-19 10:03:00,投资理财,余额宝,,银行卡定时转入攒着,不计收支,1000.00,余额宝,交易成功,T5,M5,,',
      '2026-10-19 10:04:00,充值缴费,江苏交通一卡通有限公司,,充值,不计收支,20.00,支付宝余额,交易成功,T6,M6,,',
    ].join('\n');

    final drafts = parseAlipayCsv(text).drafts;

    // 小荷包里的真实消费：钱确实花了，按支出入账。
    expect(drafts[0].flowHint, FlowHint.none);
    expect(drafts[0].categoryHint, '餐饮美食');
    expect(drafts[0].direction, Direction.outflow);
    expect(drafts[0].accountHint, '支付宝小荷包(恋爱基金)');
    // 小荷包转出、花呗还款、提现、余额宝转入、一卡通充值都是内部流转。
    for (var i = 1; i < drafts.length; i++) {
      expect(drafts[i].flowHint, FlowHint.transfer, reason: 'row $i');
    }
  });

  test('A-06 组合支付只取第一个真实出资账户，优惠段不生成账户', () {
    const header =
        '交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,';
    final text = [
      header,
      '2026-11-04 17:54:39,餐饮美食,懒猫社长中海国际店,,2000466499551339,支出,29.67,花呗&碰一下立减,交易成功,C1,,,',
      '2026-11-09 09:00:01,投资理财,北京火山引擎科技有限公司,,火山引擎订单,不计收支,47.40,账户余额&支付宝小荷包(水电煤气（250）),交易成功,C2,,,',
      '2026-09-11 18:26:05,餐饮美食,懒猫社长中海国际店,,2000456268345061,支出,7.35,工商银行储蓄卡(5590)&碰一下立减&晚餐到店红包,交易成功,C3,,,',
      '2026-08-19 12:09:51,餐饮美食,南京麒麟创智生活服务有限公司,,公共服务平台餐厅,支出,12.92,红包&花呗,交易成功,C4,,,',
      '2026-08-19 12:09:51,餐饮美食,南京麒麟创智生活服务有限公司,,公共服务平台餐厅,支出,12.92,红包,交易成功,C5,,,',
      '2026-08-17 12:09:08,餐饮美食,南京麒麟创智生活服务有限公司,,公共服务平台餐厅,支出,12.92,余额宝 & 红包,交易成功,C6,,,',
    ].join('\n');

    final drafts = parseAlipayCsv(text).drafts;

    expect(drafts[0].accountHint, '花呗');
    expect(drafts[0].amountCents, 2967);
    expect(drafts[1].accountHint, '账户余额');
    expect(drafts[1].amountCents, 4740);
    expect(drafts[2].accountHint, '工商银行储蓄卡(5590)');
    expect(drafts[2].amountCents, 735);
    expect(drafts[3].accountHint, '花呗');
    expect(drafts[4].accountHint, '支付宝余额');
    expect(drafts[5].accountHint, '余额宝');
  });

  test('A-07 退款行记为流入，便于和原支出折叠', () {
    const header =
        '交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,';
    final text = [
      header,
      '2026-09-16 18:14:21,退款,高德顺风车,,退款-高德顺风车订单,不计收支,15.98,工商银行储蓄卡(5590),退款成功,'
          '2026091623001496371455068043_a_10560153001120085909528048_1_1598,M1,,',
    ].join('\n');

    final draft = parseAlipayCsv(text).drafts.single;

    expect(draft.direction, Direction.inflow);
    expect(draft.status, TxnStatus.refunded);
    expect(draft.flowHint, FlowHint.transfer);
  });
}
