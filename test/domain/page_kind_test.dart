import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/domain/parser/wechat_transfer.dart';

final t0 = DateTime(2026, 11, 15, 14, 32);

PaymentPageText iosPage(
  List<String> lines, {
  PageKind? pageKind,
  String packageName = 'ios.wechat',
  String activity = 'ios.shortcut',
  bool enrichment = false,
}) => PaymentPageText(
  packageName: packageName,
  activity: activity,
  lines: lines,
  pageKind: pageKind,
  enrichment: enrichment,
);

void main() {
  test('K-01 iOS 结果页按 pageKind 解析，不依赖 Activity', () {
    final result = parsePaymentPage(
      iosPage(const [
        '支付成功',
        '¥ 23.00',
        '商户全称：咖啡店',
        '支付时间 2026-11-15 14:30:05',
      ], pageKind: PageKind.result),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 2300);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '零钱');
    expect(draft.description, '微信支付页面');
  });

  test('K-02 iOS 转账详情按 pageKind 进微信转账状态机', () {
    final result = parseWechatTransferPage(
      iosPage(const [
        '转账给 方晶',
        '1.00',
        '待对方收款',
        '零钱',
        '转账时间',
        '2026年11月15日 14:05:21',
        '账单详情',
      ], pageKind: PageKind.transferDetail),
      recordedAt: t0,
    );

    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.initiated);
    expect(observation.amountCents, 100);
    expect(observation.counterparty, '方晶');
  });

  test('K-03 pageKind=history 不靠 Activity 正则也能拒收', () {
    final result = parsePaymentPage(
      iosPage(
        const ['支付成功', '¥ 12.00', '实付款 12.00'],
        pageKind: PageKind.history,
        activity: 'com.example.not_a_detail_activity',
      ),
      recordedAt: t0,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.field, '页面');
  });

  test('K-04 pageKind 为空时保持 Android 旧行为', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.framework.app.UIPageFragmentActivity',
        lines: ['支付成功', '¥ 12.00'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.amountCents, 1200);
  });

  test('K-05 详情页没有 enrichment 时拒收，有则只作补充证据', () {
    final rejected = parsePaymentPage(
      iosPage(const ['账单详情', '实付款 12.00'], pageKind: PageKind.detail),
      recordedAt: t0,
    );
    expect(rejected.drafts, isEmpty);
    expect(rejected.issues.single.field, '页面');

    final enrichment = parsePaymentPage(
      iosPage(
        const ['账单详情', '实付款 12.00'],
        pageKind: PageKind.detail,
        enrichment: true,
      ),
      recordedAt: t0,
    );
    expect(enrichment.issues, isEmpty);
    expect(enrichment.drafts.single.enrichmentOnly, isTrue);
  });

  test('K-06 适配文件按 sources/pageKinds 匹配 iOS 页面', () {
    const match = PageExtensionMatch(
      packageName: 'com.tencent.mm',
      sources: ['com.tencent.mm', 'ios.wechat'],
      pageKinds: [PageKind.result],
      anyLineContains: ['支付成功'],
    );
    final page = iosPage(const ['支付成功', '¥ 12.00'], pageKind: PageKind.result);

    expect(match.matches(page, page.lines), isTrue);
    expect(
      match.matches(
        iosPage(const ['支付成功', '¥ 12.00'], pageKind: PageKind.transferDetail),
        const ['支付成功', '¥ 12.00'],
      ),
      isFalse,
    );
  });

  test('K-07 内置微信适配文件声明了 iOS 来源 key', () {
    final extension = PageExtension.fromJsonString(
      File('assets/pages/wechat_transfer_out.json').readAsStringSync(),
    );

    expect(
      extension.match.sources,
      containsAll(['com.tencent.mm', 'ios.wechat']),
    );
  });

  test('K-08 PageKind.fromName 只接受已知类型', () {
    expect(PageKind.fromName('transferDetail'), PageKind.transferDetail);
    expect(PageKind.fromName('unknown'), PageKind.unknown);
    expect(PageKind.fromName('nope'), isNull);
    expect(PageKind.fromName(null), isNull);
  });
}
