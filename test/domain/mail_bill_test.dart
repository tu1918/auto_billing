import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/domain/rules/mail_bill.dart';

void main() {
  test('识别微信与支付宝账单附件', () {
    expect(
      billSourceOfAttachment('微信支付账单(20261001-20261031).zip'),
      BillSource.wechatCsv,
    );
    expect(
      billSourceOfAttachment('微信支付账单(20261001-20261031).csv'),
      BillSource.wechatCsv,
    );
    expect(
      billSourceOfAttachment('支付宝交易明细(20261001-20261031).zip'),
      BillSource.alipayCsv,
    );
    expect(
      billSourceOfAttachment('支付宝账单(20261001-20261031).csv'),
      BillSource.alipayCsv,
    );
    expect(
      billSourceOfAttachment('支付宝小荷包余额收支明细_20261108.zip'),
      BillSource.pouchCsv,
    );
    expect(
      billSourceOfAttachment('attachment.zip', subject: '支付宝小荷包余额收支明细'),
      BillSource.pouchCsv,
    );
    expect(
      billSourceOfAttachment('alipay_record_20261001_20261031.csv'),
      BillSource.alipayCsv,
    );
    expect(
      billSourceOfAttachment('wechat_bill_20261001_20261031.zip'),
      BillSource.wechatCsv,
    );
    expect(
      billSourceOfAttachment('download.zip', subject: '支付宝交易明细'),
      BillSource.alipayCsv,
    );
    expect(
      billSourceOfAttachment('京东交易流水(申请时间2026年11月08日19时47分53秒)_791.zip'),
      BillSource.jdCsv,
    );
    expect(billSourceOfAttachment('京东交易流水.csv'), BillSource.jdCsv);
    expect(
      billSourceOfAttachment('美团账单(20260908-20261108)——【解压密码请在申请记录页查看】.zip'),
      BillSource.meituanCsv,
    );
    expect(
      billSourceOfAttachment('attachment.zip', subject: '美团账单'),
      BillSource.meituanCsv,
    );
  });

  test('非账单附件不会被误认', () {
    expect(billSourceOfAttachment('logo.png'), isNull);
    expect(billSourceOfAttachment('账单说明.txt'), isNull);
    expect(billSourceOfAttachment('支付宝logo.zip'), isNull);
    expect(billSourceOfAttachment('京东logo.zip'), isNull);
    expect(billSourceOfAttachment('美团logo.png'), isNull);
    expect(
      billSourceOfAttachment('attachment.zip', subject: '微信支付账单'),
      BillSource.wechatCsv,
    );
  });

  test('抖音账单停用期间附件不识别、邮件也不当候选', () {
    expect(
      billSourceOfAttachment('dy_202611081930340510073666374128477.zip'),
      isNull,
    );
    expect(billSourceOfAttachment('抖音支付交易流水.pdf'), isNull);
    expect(
      billSourceOfAttachment('attachment.pdf', subject: '抖音支付账单'),
      isNull,
    );
    expect(
      looksLikeBillMail(
        subject: '抖音支付交易记录',
        from: 'douyinpay@douyin.com',
      ),
      isFalse,
    );
    expect(looksLikeBillMail(subject: '【抖音】你申请的交易记录已生成'), isFalse);
    expect(
      looksLikeBillMail(subject: '付款成功', from: 'service@douyin.com'),
      isFalse,
    );
  });

  test('普通邮件不会被当成账单候选', () {
    expect(looksLikeBillMail(subject: '周末一起吃饭'), isFalse);
    expect(
      looksLikeBillMail(subject: 'Newsletter', from: 'news@example.com'),
      isFalse,
    );
  });

  test('从附件名解析账单区间', () {
    final period = billPeriodOfFileName('微信支付账单(20261001-20261031).zip');
    expect(period, isNotNull);
    expect(period!.start, DateTime(2026, 10, 1));
    expect(period.end, DateTime(2026, 10, 31));

    final dashed = billPeriodOfFileName('支付宝交易明细(2026-10-01-2026-10-31).zip');
    expect(dashed!.start, DateTime(2026, 10, 1));
    expect(dashed.end, DateTime(2026, 10, 31));

    final english = billPeriodOfFileName('alipay_record_20261001_20261031.zip');
    expect(english!.start, DateTime(2026, 10, 1));
    expect(english.end, DateTime(2026, 10, 31));
  });

  test('非法或不存在的区间返回 null', () {
    expect(billPeriodOfFileName('微信支付账单.zip'), isNull);
    expect(billPeriodOfFileName('微信支付账单(20261301-20261331).zip'), isNull);
    expect(billPeriodOfFileName('微信支付账单(20261031-20261001).zip'), isNull);
  });
}
