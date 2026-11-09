import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/notify.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/domain/parser/sms.dart';

final t0 = DateTime(2026, 11, 9, 10, 31);

const _wechatActivity =
    'com.tencent.mm.framework.app.UIPageFragmentActivity';
const _alipayActivity = 'com.eg.android.AlipayGphone.AlipayLogin';

void main() {
  test('P-01 微信支付成功页解析出金额、商户、交易号与显式时间', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: [
          '支付成功',
          '¥ 12.00',
          '商户全称：便利店',
          '支付时间 2026-11-09 10:30:12',
          '交易单号 4200001234202611091234567890',
        ],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 1200);
    expect(draft.direction, Direction.outflow);
    expect(draft.counterparty, '便利店');
    expect(draft.externalId, '4200001234202611091234567890');
    expect(draft.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
    expect(draft.accountHint, '零钱');
    expect(draft.timeExplicit, isTrue);
    expect(draft.counterpartyExplicit, isTrue);
  });

  test('P-02 优惠/红包金额不抢占实付金额', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: [
          '支付成功',
          '实付款 12.00',
          '优惠 3.00',
          '红包 1.00',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-03 多个实付金额不猜', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: [
          '支付成功',
          '实付款 12.00',
          '实付款 10.00',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.map((issue) => issue.field), contains('金额'));
  });

  test('P-04 密码页/历史账单页拒绝', () {
    // 两个页面都有成功词，只有拒绝词能解释为什么没有 draft。
    final password = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '请输入支付密码', '¥ 12.00'],
      ),
      recordedAt: t0,
    );
    expect(password.drafts, isEmpty);
    expect(password.issues.single.message, contains('请输入支付密码'));

    final history = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: _alipayActivity,
        lines: ['支付成功', '全部账单', '¥ 12.00'],
      ),
      recordedAt: t0,
    );
    expect(history.drafts, isEmpty);
    expect(history.issues.single.message, contains('全部账单'));
  });

  test('P-10 结果页上的「账单详情」「交易详情」入口不影响解析', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: [
          '支付成功',
          '¥ 12.00',
          '商户全称：便利店',
          '账单详情',
          '交易详情',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-11 历史/详情 Activity 页拒绝', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        lines: ['支付成功', '¥ 12.00'],
      ),
      recordedAt: t0,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.field, '页面');
    expect(result.issues.single.message, contains('历史账单页'));
  });

  test('P-05 无交易号仍解析', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00', '商户全称：便利店'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.externalId, isNull);
    expect(draft.occurredAt, t0);
    expect(draft.timeExplicit, isFalse);

    // 页面文本没有单号时，退回采集侧读到的 orderId。
    final withPageOrder = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00'],
        orderId: '4200009999202611090000000001',
      ),
      recordedAt: t0,
    );
    expect(
      withPageOrder.drafts.single.externalId,
      '4200009999202611090000000001',
    );
  });

  test('P-06 支付宝收款到账为流入', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: _alipayActivity,
        lines: [
          '收款到账',
          '收款金额 5.00',
          '付款方 张三',
          '账单详情',
        ],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.description, '支付宝页面');
  });

  test('P-08 页面来源映射', () {
    expect(sourceOf(CaptureKind.wechatPage), TxnSource.page);
    expect(platformOf(CaptureKind.alipayPage), TxnPlatform.alipay);
    expect(platformOf(CaptureKind.wechatPage), TxnPlatform.wechat);
  });

  test('P-09 通知与短信标注字段显式性', () {
    final notify = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付凭证 付款金额 ¥12.00 收款方 便利店 支付方式 零钱',
      recordedAt: t0,
    ).drafts.single;
    expect(notify.timeExplicit, isFalse);
    expect(notify.counterpartyExplicit, isTrue);

    final sms = parseBankSms(
      '【招商银行】您账户1234于11月06日12:30向某某支付12.00元，余额1,234.56元。',
      recordedAt: DateTime(2026, 11, 6, 12, 31),
    ).drafts.single;
    expect(sms.timeExplicit, isTrue);
    expect(sms.counterpartyExplicit, isFalse);
  });
}
