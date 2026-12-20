import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_rules.dart';
import 'package:flowledger/ports/billing_watcher.dart';

final t0 = DateTime(2026, 11, 9, 10, 31);

const _wechatActivity = 'com.tencent.mm.framework.app.UIPageFragmentActivity';
const _remittanceActivity =
    'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI';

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
          'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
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

  test('手动 iOS 页面事件不进专用状态机，交给通用解析', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'ios-manual-1',
        kind: CaptureKind.page,
        payload: ['支付成功', '¥12.00', '付款方式', '零钱'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'ios.manual',
          'pageKind': 'result',
          'manual': 'true',
          'sourceHint': '微信支付',
        },
      ),
    );

    expect(result.issues, isEmpty);
    expect(result.wechatTransfer, isNull);
    expect(result.drafts.single.amountCents, 1200);
    expect(result.drafts.single.channel, 'wechat');
  });

  test('手动 iOS 页面先识别页面类型，命中后由该页规则独占解析', () {
    final extensions = [
      for (final file in Directory('assets/pages').listSync().whereType<File>())
        PageExtension.fromJsonString(file.readAsStringSync()),
    ];
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'ios-manual-identity-hit',
        kind: CaptureKind.page,
        payload: [
          '支付成功',
          '回首页',
          '¥9.80',
          '某商户',
          '付款方式',
          '工商银行储蓄卡（5590）',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'ios.manual',
          'manual': 'true',
          'sourceHint': '支付宝',
        },
      ),
      extensions: extensions,
    );

    // 收银台表征已命中，但它的三个金额正则都不匹配这份布局。
    // 此时必须由页面规则明确报错，不能再退回通用规则猜出 9.80。
    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('未识别到金额'));
  });

  test('手动 iOS 页面同时命中多个页面类型时直接报冲突', () {
    final base = PageExtension.fromJsonString(
      File('assets/pages/alipay_cashier.json').readAsStringSync(),
    ).toJson();
    PageExtension conflicting(String id) => PageExtension.fromJson({
      ...base,
      'id': id,
      'identity': [
        {'regex': '冲突页面', 'meaning': '测试冲突'},
      ],
    });
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'ios-manual-identity-conflict',
        kind: CaptureKind.page,
        payload: '冲突页面',
        occurredAt: t0,
        meta: const {'package': 'ios.manual', 'manual': 'true'},
      ),
      extensions: [conflicting('demo.a'), conflicting('demo.b')],
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('页面类型冲突'));
    expect(result.issues.single.message, contains('demo.a'));
    expect(result.issues.single.message, contains('demo.b'));
  });

  test('C-01 出账页 → 空 drafts + 转账观察', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'e1',
        kind: CaptureKind.wechatPage,
        payload: [
          '转账给 方晶',
          '1.00',
          '待对方收款',
          '零钱',
          '转账时间',
          '2026年11月14日 10:05:21',
          '账单详情',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': _remittanceActivity,
        },
      ),
    );
    expect(result.drafts, isEmpty);
    expect(result.wechatTransfer!.kind, WechatTransferEventKind.initiated);
  });

  test('C-02 已退还页 → 0 流水 0 issue，不当收入', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'e2',
        kind: CaptureKind.wechatPage,
        payload: ['1.00', '已退还', '零钱'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': _remittanceActivity,
        },
      ),
    );
    expect(result.drafts, isEmpty);
    expect(result.issues, isEmpty);
    expect(result.wechatTransfer, isNull);
  });

  test('C-03 已确认的对方转入：转账线直接出收入，时间用收款时间', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'e3',
        kind: CaptureKind.wechatPage,
        payload: [
          '你己收款,资全已存入零钱',
          '1.00',
          '零钱余額',
          '转账时间',
          '2026年11月14日 09:47:46',
          '收款时间',
          '2026年11月14日 09:47:54',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': _remittanceActivity,
        },
      ),
    );
    final draft = result.drafts.single;
    expect(draft.direction, Direction.inflow);
    expect(draft.occurredAt, DateTime(2026, 11, 14, 9, 47, 54));
    expect(result.wechatTransfer, isNull);
  });

  test('C-05 无金额、无对方的转账终态通知 → 终态观察，不生成流水', () {
    final result = parseNotifyEvent(
      CapturedEvent(
        id: 'n1',
        kind: CaptureKind.wechatNotify,
        payload: '微信转账\n对方已收款',
        occurredAt: t0,
        meta: const {},
      ),
    );
    expect(result.drafts, isEmpty);
    expect(result.issues, isEmpty);
    expect(result.wechatTransfer!.kind, WechatTransferEventKind.confirmed);
    expect(result.wechatTransfer!.counterparty, '');
    expect(result.wechatTransfer!.amountCents, isNull);
    expect(result.wechatTransfer!.occurredAt, t0);
  });

  test('C-06 普通微信支付通知仍走原解析器', () {
    final result = parseNotifyEvent(
      CapturedEvent(
        id: 'n2',
        kind: CaptureKind.wechatNotify,
        payload: '微信支付\n付款成功 ¥12.00',
        occurredAt: t0,
        meta: const {},
      ),
    );
    expect(result.wechatTransfer, isNull);
    expect(result.drafts.single.direction, Direction.outflow);
  });

  test('C-07 已续费通知进入流水，提醒类通知不产出', () {
    final renewed = parseNotifyEvent(
      CapturedEvent(
        id: 'n3',
        kind: CaptureKind.wechatNotify,
        payload: '腾讯视频\n已续费 ￥15.0',
        occurredAt: t0,
        meta: const {},
      ),
    );
    expect(renewed.issues, isEmpty);
    final draft = renewed.drafts.single;
    expect(draft.amountCents, 1500);
    expect(draft.direction, Direction.outflow);
    expect(draft.counterparty, '腾讯视频');
    expect(draft.accountInferred, isTrue);

    final reminder = parseNotifyEvent(
      CapturedEvent(
        id: 'n4',
        kind: CaptureKind.wechatNotify,
        payload: '即将续费 ￥15.0',
        occurredAt: t0,
        meta: const {},
      ),
    );
    expect(reminder.drafts, isEmpty);
    expect(reminder.issues, isNotEmpty);
  });

  test('I-14 iOS 页面事件按 meta.pageKind 进转账状态机', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'ios-page-1',
        kind: CaptureKind.wechatPage,
        payload: [
          '转账给 方晶',
          '1.00',
          '待对方收款',
          '零钱',
          '转账时间',
          '2026年11月14日 10:05:21',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'ios.wechat',
          'activity': 'ios.shortcut',
          'pageKind': 'transferDetail',
        },
      ),
    );

    expect(result.drafts, isEmpty);
    expect(result.wechatTransfer!.kind, WechatTransferEventKind.initiated);
  });

  test('真机 OCR 小程序交易详情：商戶/储蓋卡误字归一后按标签取字段', () {
    final extension = PageExtension.fromJsonString(
      File('assets/pages/wechat_appbrand_bill_detail.json').readAsStringSync(),
    );
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'page-appbrand-1',
        kind: CaptureKind.wechatPage,
        payload: [
          '♡喜欢',
          '美团美团',
          '等985万+人喜欢',
          'の小程序',
          '特价处卖团购>',
          '交易详情',
          '服务',
          '-79.00',
          '姜团',
          '支付成功',
          '当前状态',
          '支付时间',
          '2026年11月16日20:40:38',
          '商品',
          'Meituan-毛茸茸·宠动园',
          '商戶全称',
          '南京市江宁区宠窝宠物店(个体工商',
          '户)',
          '|收单机构',
          '北京钱袋宝支付技术有限公司',
          '支付方式',
          '工商银行储蓋卡(5590)',
          '交易单号',
          '4500000515202611166586307577',
          '商戶单号',
          '0461368606988525304007503',
          '交易服务',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.appbrand.ui.AppBrandPluginUI',
          'pageKind': 'result',
          'ocr': 'true',
        },
      ),
      extensions: [extension],
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 7900);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.counterparty, '南京市江宁区宠窝宠物店(个体工商');
    expect(draft.description, 'Meituan-毛茸茸·宠动园');
    expect(draft.occurredAt, DateTime(2026, 11, 16, 20, 40, 38));
    expect(draft.externalId, '4500000515202611166586307577');
  });

  test('页面事件：微信支付 H5 交易详情页（MMWebViewUI）OCR 误字也能入账', () {
    final extensions = [
      for (final file in Directory('assets/pages').listSync().whereType<File>())
        PageExtension.fromJsonString(file.readAsStringSync()),
    ];

    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'page-h5',
        kind: CaptureKind.wechatPage,
        payload: [
          '交易详情',
          '-8.00',
          '美团',
          '当前状态',
          '支付成功',
          '支付时闻',
          '2026年11月17日 08:12:30',
          '商品 早餐',
          '商戶金称',
          '某某早餐店',
          '收单机构 财付通',
          '支付万式',
          '工商銀行储著卡(5590)',
          '交易单号',
          '4500000515202611171234567890',
        ].join('\n'),
        occurredAt: DateTime(2026, 11, 17, 9, 30),
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.webview.ui.tools.MMWebViewUI',
          'ocr': 'true',
        },
      ),
      extensions: extensions,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 800);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.counterparty, '某某早餐店');
    expect(draft.occurredAt, DateTime(2026, 11, 17, 8, 12, 30));
    expect(draft.externalId, '4500000515202611171234567890');
  });

  test('页面事件：微信支付账单详情（真实 OCR 原文，含「全部账单」入口）', () {
    final extensions = [
      for (final file in Directory('assets/pages').listSync().whereType<File>())
        PageExtension.fromJsonString(file.readAsStringSync()),
    ];

    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'page-h5-real',
        kind: CaptureKind.wechatPage,
        payload: [
          'X',
          '全部账单',
          '南京麒麟创智生活服务有限公司',
          '-8.00',
          '当前状态',
          '支付成功',
          '支付时间',
          '2026年11月17日 08:19:50',
          '公共脹务平台餐厅',
          '商品',
          '商戶全祢',
          '收单机构',
          '拉卡拉支付股份有限公司',
          '支付方式',
          '工商銀行儲蓄卡(5590)',
          '支付说明',
          '优先支付方式零钱余颜不足,已自动更',
          '换支付方式完成支付',
          '交易单号',
          '4200003235202611178826097450',
          '商戶单号',
          '可在支持的商户扫码退款',
          '7895086888590064',
          '账单服务',
          'B发起群收款',
          '对订单有疑惑',
        ].join('\n'),
        occurredAt: DateTime(2026, 11, 17, 11, 3),
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.webview.ui.tools.MMWebViewUI',
          'orderId': '4200003235202611178826097450',
          'ocr': 'true',
        },
      ),
      extensions: extensions,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 800);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.counterparty, '南京麒麟创智生活服务有限公司');
    expect(draft.occurredAt, DateTime(2026, 11, 17, 8, 19, 50));
    expect(draft.externalId, '4200003235202611178826097450');
  });

  test('iOS 截图没填来源提示时，用「记录应用活动」的前台 App 判断渠道', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'ios-activity-1',
        kind: CaptureKind.page,
        payload: ['支付成功', '¥12.00', '付款方式', '零钱'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'ios.manual',
          'pageKind': 'result',
          'manual': 'true',
          'sourceHint': '',
          'activityHint': '微信',
        },
      ),
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.channel, 'wechat');
  });

  test('显式来源提示优先于前台 App 线索', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'ios-activity-2',
        kind: CaptureKind.page,
        payload: ['支付成功', '¥12.00', '付款方式', '余额宝'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'ios.manual',
          'pageKind': 'result',
          'manual': 'true',
          'sourceHint': '支付宝',
          'activityHint': '微信',
        },
      ),
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.channel, 'alipay');
  });
  // Android 分享截图入口：Kotlin 只做技术守卫，送来的是 `page` 事件 +
  // `manual=true` + `entry=share`，没有包名也没有 Activity。
  CapturedEvent sharedScreenshot({
    required String id,
    required List<String> lines,
    String activityHint = '',
    String ocr = 'true',
  }) => CapturedEvent(
    id: id,
    kind: CaptureKind.page,
    payload: lines.join('\n'),
    occurredAt: t0,
    meta: {
      'package': 'android.share',
      'sourceHint': '',
      'activityHint': activityHint,
      'entry': 'share',
      'manual': 'true',
      'ocr': ocr,
      'imageSha256': 'a' * 64,
      'enrichment': 'false',
      'truncated': 'false',
    },
  );

  test('分享截图：没有 Activity 也能按渠道词识别成微信支付，OCR 误字归一', () {
    final result = parsePaymentPageEvent(
      sharedScreenshot(
        id: 'share-wechat-1',
        lines: const [
          '微信支付',
          '支付成功',
          '¥ 12.00',
          '商戶全称：便利店',
          '交易单号 4200001234202611091234567890',
        ],
      ),
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.channel, 'wechat');
    expect(draft.amountCents, 1200);
    expect(draft.accountHint, '零钱');
    // 「商戶全称」是中文 OCR 的常见误字，归一后才能按标签取到对方。
    expect(draft.counterparty, '便利店');
    expect(draft.externalId, '4200001234202611091234567890');
  });

  test('分享截图：支付宝渠道词命中时按支付宝解析', () {
    final result = parsePaymentPageEvent(
      sharedScreenshot(
        id: 'share-alipay-1',
        lines: const ['支付宝', '收款到账', '收款金额 5.00', '付款方 张三'],
      ),
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.channel, 'alipay');
    expect(draft.amountCents, 500);
    expect(draft.direction, Direction.inflow);
  });

  test('分享截图：来源 App 是微信时用 activityHint 定渠道，且不因缺 Activity 被拒', () {
    final result = parsePaymentPageEvent(
      sharedScreenshot(
        id: 'share-wechat-2',
        // 页面文字里没有渠道词，只能靠分享来源。
        lines: const ['支付成功', '¥ 12.00'],
        activityHint: 'com.tencent.mm',
      ),
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.channel, 'wechat');
    expect(result.drafts.single.amountCents, 1200);
  });

  test('分享截图：不是支付页的图片只出问题，不生成流水', () {
    final result = parsePaymentPageEvent(
      sharedScreenshot(id: 'share-noise-1', lines: const ['今天天气不错', '气温 22 度']),
    );

    expect(result.drafts, isEmpty);
    expect(result.issues, isNotEmpty);
  });

  test('分享截图：非 OCR 来源不做微信误字归一', () {
    final result = parsePaymentPageEvent(
      sharedScreenshot(
        id: 'share-wechat-3',
        lines: const ['微信支付', '支付成功', '¥ 12.00', '商戶全称：便利店'],
        ocr: 'false',
      ),
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.counterparty, isNot('便利店'));
  });

  test('后台页面采集仍按 Activity 校验，手动豁免不外溢', () {
    final result = parsePaymentPageEvent(
      CapturedEvent(
        id: 'page-background-1',
        kind: CaptureKind.wechatPage,
        payload: ['支付成功', '¥ 12.00'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.ui.LauncherUI',
        },
      ),
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('非结果页 Activity'));
  });

  test('channelHintOfLines：命中最多的渠道胜出，没有渠道词返回 null', () {
    expect(channelHintOfLines(const ['微信支付', '已存入零钱']), 'wechat');
    expect(channelHintOfLines(const ['支付宝', '余额宝']), 'alipay');
    expect(channelHintOfLines(const ['微信支付', '支付宝', '支付宝', '花呗']), 'alipay');
    expect(channelHintOfLines(const ['今天天气不错']), isNull);
    expect(channelHintOfLines(const []), isNull);
  });
}
