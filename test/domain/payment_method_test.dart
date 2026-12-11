import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/payment_method.dart';
import 'package:flowledger/domain/parser/payment_method.dart';
import 'package:flowledger/domain/parser/payment_method_recognizers.dart';

void main() {
  test('Alipay recognizer parses a payment-method click event', () {
    final event = PaymentMethodEvent(
      packageName: 'com.taobao.taobao',
      activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
      lines: const ['工商银行', '储蓄卡(5590)', '优先使用此方式，按支付顺序完成付款'],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [
        WechatPaymentMethodRecognizer(),
        AlipayPaymentMethodRecognizer(),
      ],
    );

    expect(observation?.platform, PaymentMethodPlatform.alipay);
    expect(observation?.method, '工商银行储蓄卡(5590)');
  });

  test('WeChat recognizer parses a labeled payment-method line', () {
    final event = PaymentMethodEvent(
      packageName: 'com.tencent.mm',
      activity: 'com.tencent.mm.plugin.remittance.ui.RemittanceUI',
      lines: const ['转账给 方晶', '1.00', '付款方式', '零钱通'],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [
        WechatPaymentMethodRecognizer(),
        AlipayPaymentMethodRecognizer(),
      ],
    );

    expect(observation?.platform, PaymentMethodPlatform.wechat);
    expect(observation?.method, '零钱通');
  });

  test('Unmatched package returns null', () {
    final event = PaymentMethodEvent(
      packageName: 'com.example.app',
      activity: 'com.example.MainActivity',
      lines: const ['工商银行', '储蓄卡(5590)'],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    expect(
      recognizePaymentMethod(
        event,
        recognizers: const [
          WechatPaymentMethodRecognizer(),
          AlipayPaymentMethodRecognizer(),
        ],
      ),
      isNull,
    );
  });

  test('Alipay dialog activity still matches by package', () {
    final event = PaymentMethodEvent(
      packageName: 'com.taobao.taobao',
      activity: 'android.app.Dialog',
      lines: const ['招商银行信用卡(8388)'],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [
        WechatPaymentMethodRecognizer(),
        AlipayPaymentMethodRecognizer(),
      ],
    );

    expect(observation?.method, '招商银行信用卡(8388)');
  });

  test('Alipay cashier page prefers the labeled method over promo text', () {
    final event = PaymentMethodEvent(
      packageName: 'com.taobao.taobao',
      activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
      lines: const [
        '收银台',
        '订单金额 ¥89.90',
        '花呗分期立减 3 元',
        '付款方式',
        '招商银行信用卡(8388)',
        '立即支付',
      ],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [AlipayPaymentMethodRecognizer()],
    );

    expect(observation?.method, '招商银行信用卡(8388)');
  });

  test('WeChat cashier page parses a same-line payment method', () {
    final event = PaymentMethodEvent(
      packageName: 'com.tencent.mm',
      activity: 'com.tencent.mm.plugin.remittance.ui.RemittanceUI',
      lines: const ['转账给 方晶', '¥ 1.00', '付款方式 零钱通', '确认转账'],
      occurredAt: DateTime(2026, 12, 9, 18, 36),
    );

    final observation = recognizePaymentMethod(
      event,
      recognizers: const [WechatPaymentMethodRecognizer()],
    );

    expect(observation?.method, '零钱通');
  });

  test('Taobao cashier maps to the Alipay platform', () {
    expect(
      paymentPlatformOfPage(
        'com.taobao.taobao',
        'com.alipay.android.msp.ui.views.MspContainerActivity',
      ),
      PaymentMethodPlatform.alipay,
    );
  });
}
