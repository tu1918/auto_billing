import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/ports/billing_watcher.dart';

final _t0 = DateTime(2026, 11, 12, 10, 30);

void main() {
  test('A-40 采集事件把 hidden 与 visitId 交给页面解析器', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'e1',
        kind: CaptureKind.alipayPage,
        payload: '支付成功\n¥ 12.00',
        occurredAt: _t0,
        meta: const {
          'package': 'com.eg.android.AlipayGphone',
          'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          'hidden': '交易单号 2026111222001234567890',
          'visitId': 'page-1',
          'enrichment': 'false',
        },
      ),
    );

    final draft = result.drafts.single;
    expect(draft.externalId, '2026111222001234567890');
    expect(draft.visitId, 'page-1');
    expect(draft.enrichmentOnly, isFalse);
  });

  test('A-41 详情页采集事件解析成补充草稿', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'e2',
        kind: CaptureKind.alipayPage,
        payload: [
          '账单详情',
          '交易单号 2026111222001234567890',
          '支付时间 2026-11-12 10:28:30',
          '付款方式 花呗',
        ].join('\n'),
        occurredAt: _t0,
        meta: const {
          'package': 'com.eg.android.AlipayGphone',
          'activity': 'com.alipay.mobile.bill.ui.BillDetailActivity',
          'visitId': 'page-1',
          'enrichment': 'true',
          'pageKind': 'detail',
        },
      ),
    );

    final draft = result.drafts.single;
    expect(draft.enrichmentOnly, isTrue);
    expect(draft.externalId, '2026111222001234567890');
    expect(draft.accountHint, '花呗');
  });
}
