import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/ports/billing_watcher.dart';

final t0 = DateTime(2026, 11, 9, 10, 31);

const _wechatActivity =
    'com.tencent.mm.framework.app.UIPageFragmentActivity';
const _alipayActivity = 'com.eg.android.AlipayGphone.AlipayLogin';

void main() {
  test('页面事件：微信支付页解析出零钱账户与金额', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'page-1',
        kind: CaptureKind.wechatPage,
        payload: [
          '支付成功',
          '¥ 12.00',
          '商户全称：便利店',
          '交易单号 4200001234202611091234567890',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': _wechatActivity,
          'windowId': '42',
          'truncated': 'false',
        },
      ),
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1200);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '零钱');
    expect(draft.description, '微信支付页面');
    expect(draft.counterparty, '便利店');
    expect(draft.externalId, '4200001234202611091234567890');
  });

  test('页面事件：支付宝收款页为流入，meta 单号兜底', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'page-2',
        kind: CaptureKind.alipayPage,
        payload: ['收款到账', '收款金额 5.00', '付款方 张三'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.eg.android.AlipayGphone',
          'activity': _alipayActivity,
          'orderId': '2026110900001',
        },
      ),
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 500);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.description, '支付宝页面');
    expect(draft.externalId, '2026110900001');
  });

  test('页面事件：非页面来源返回「来源」问题', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'notify-1',
        kind: CaptureKind.wechatNotify,
        payload: '支付成功 ¥ 12.00',
        occurredAt: t0,
        meta: const {'package': 'com.tencent.mm'},
      ),
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.field, '来源');
  });
}
