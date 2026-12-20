import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/notify.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/domain/parser/sms.dart';

final t0 = DateTime(2026, 11, 9, 10, 31);

const _wechatActivity = 'com.tencent.mm.framework.app.UIPageFragmentActivity';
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
        lines: ['支付成功', '实付款 12.00', '优惠 3.00', '红包 1.00'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-02b 分行时下一行的优惠金额不会被当成实付', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '实付款', '优惠 3.00', '¥ 12.00'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-03 多个实付金额保留候选等待用户选择', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '实付款 12.00', '实付款 10.00'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 0);
    expect(draft.amountCandidatesCents, containsAll(<int>[1000, 1200]));
    expect(draft.needsAmountChoice, isTrue);
  });

  test('P-04 密码页拒绝', () {
    // 密码页也有成功词，只有拒绝词能解释为什么没有 draft。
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
  });

  test('P-04b 「全部账单」入口不当作历史账单关键词', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        pageKind: PageKind.result,
        manualRecognition: true,
        sourceHint: '微信支付',
        lines: [
          '微信支付',
          '全部账单',
          '支付成功',
          '¥ 23.00',
          '支付时间 2026-11-21 14:32:05',
          '交易单号 4200001234202611211234567890',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 2300);
    expect(draft.occurredAt, DateTime(2026, 11, 21, 14, 32, 5));
    expect(draft.externalId, '4200001234202611211234567890');
  });

  test('P-10 结果页上的「账单详情」「交易详情」入口不影响解析', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00', '商户全称：便利店', '账单详情', '交易详情'],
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
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['收款到账', '收款金额 5.00', '付款方 张三', '账单详情'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.description, '支付宝页面');
  });

  test('P-12 无障碍分行文本解析出对方、付款方式、时间与单号', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: [
          '转账成功',
          '¥ 12.00',
          '收款方',
          '李四',
          '付款方',
          '张三',
          '付款方式',
          '零钱',
          '转账时间',
          '2026-11-09 10:30:12',
          '转账单号',
          '4200001234202611091234567890',
        ],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.counterparty, '李四');
    expect(draft.accountHint, '零钱');
    expect(draft.externalId, '4200001234202611091234567890');
    expect(draft.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
    expect(draft.timeExplicit, isTrue);
  });

  test('P-13 「付款方式」不会被当成付款方「式」', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00', '付款方式', '零钱'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.counterparty, isNot('式'));
    expect(draft.counterparty, isEmpty);
    expect(draft.counterpartyExplicit, isFalse);
    expect(draft.accountHint, '零钱');
  });

  test('P-13b 标签和值挤在同一个节点里也能解析', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00', '收款方便利店', '付款方式零钱'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.counterparty, '便利店');
    expect(draft.accountHint, '零钱');
  });

  test('P-14 收款页分行的付款方与金额', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['收款到账', '收款金额', '5.00', '付款方', '张三'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 500);
    expect(draft.direction, Direction.inflow);
    expect(draft.counterparty, '张三');
  });

  test('P-15 没有年份的支付时间按采集年份补全', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥ 12.00', '支付时间', '11月9日 10:30'],
      ),
      recordedAt: DateTime(2026, 11, 10, 9),
    );

    final draft = result.drafts.single;
    expect(draft.occurredAt, DateTime(2026, 11, 9, 10, 30));
    expect(draft.timeExplicit, isTrue);
  });

  test('P-16 隔几天再看一次账单，仍然合并成支付时那一笔', () {
    const lines = [
      '交易成功',
      '¥ 12.00',
      '收款方',
      '便利店',
      '付款方式',
      '零钱',
      '支付时间',
      '2026-11-09 10:30:12',
      '交易号',
      '2026110912345678',
    ];

    CsvParseResult parseOnce(DateTime recordedAt) => parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: lines,
      ),
      recordedAt: recordedAt,
    );

    final first = parseOnce(DateTime(2026, 11, 10, 20));
    final second = parseOnce(DateTime(2026, 11, 15, 8));
    final evidence = fold([
      RawCaptured(
        id: 'raw:page-1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 10, 20),
        source: CaptureKind.wechatPage,
        payload: lines.join('\n'),
        occurredAt: DateTime(2026, 11, 10, 20),
        meta: const {},
      ),
      Parsed(
        id: 'parsed:page-1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 10, 20),
        rawId: 'raw:page-1',
        parserVersion: paymentPageParserVersion,
        drafts: first.drafts,
        issues: first.issues,
      ),
      RawCaptured(
        id: 'raw:page-2',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 15, 8),
        source: CaptureKind.wechatPage,
        payload: lines.join('\n'),
        occurredAt: DateTime(2026, 11, 15, 8),
        meta: const {},
      ),
      Parsed(
        id: 'parsed:page-2',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 15, 8),
        rawId: 'raw:page-2',
        parserVersion: paymentPageParserVersion,
        drafts: second.drafts,
        issues: second.issues,
      ),
    ]);

    final view = derive(evidence);
    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
    expect(view.txnsOf().single.counterparty, '便利店');
    expect(view.txnsOf().single.externalId, '2026110912345678');
  });

  test('P-17 先有通知、后看账单，合并成同一笔并采用支付时间', () {
    const lines = [
      '交易成功',
      '¥ 12.00',
      '收款方',
      '便利店',
      '付款方式',
      '零钱',
      '支付时间',
      '2026-11-09 10:30:12',
      '交易号',
      '2026110912345678',
    ];
    final notify = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付\n支付成功 ¥12.00 收款方: 便利店',
      recordedAt: DateTime(2026, 11, 9, 10, 31),
    );
    final page = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: lines,
      ),
      recordedAt: DateTime(2026, 11, 10, 20),
    );

    final evidence = fold([
      RawCaptured(
        id: 'raw:notify-1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 9, 10, 31),
        source: CaptureKind.wechatNotify,
        payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
        occurredAt: DateTime(2026, 11, 9, 10, 31),
        meta: const {},
      ),
      Parsed(
        id: 'parsed:notify-1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 9, 10, 31),
        rawId: 'raw:notify-1',
        parserVersion: notifyParserVersion,
        drafts: notify.drafts,
        issues: notify.issues,
      ),
      RawCaptured(
        id: 'raw:page-1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 10, 20),
        source: CaptureKind.wechatPage,
        payload: lines.join('\n'),
        occurredAt: DateTime(2026, 11, 10, 20),
        meta: const {},
      ),
      Parsed(
        id: 'parsed:page-1',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 10, 20),
        rawId: 'raw:page-1',
        parserVersion: paymentPageParserVersion,
        drafts: page.drafts,
        issues: page.issues,
      ),
    ]);

    final view = derive(evidence);
    expect(view.txnsOf(), hasLength(1));
    final txn = view.txnsOf().single;
    expect(txn.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
    expect(txn.sources, {TxnSource.notify, TxnSource.page});
    expect(txn.externalId, '2026110912345678');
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

  test('P-18 支付宝首页的消息卡片不当成支付结果页', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: _alipayActivity,
        lines: [
          '首页',
          '消息盒子 记账本 记账本文件发送成功通知 1小时前',
          '苏果生活超市(中海国际社区店) 付款成功￥24.80  13小时前',
          '扫一扫',
          '收付款',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('不是支付结果页'));
  });

  test('P-19 账单详情页采用支付时间、付款方式与收款方全称', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
        lines: [
          '返回',
          '账单详情',
          '支出15元',
          '交易成功',
          '支付时间',
          '2026-11-09 12:06:14',
          '付款方式',
          '花呗 查看扣款顺序',
          '商品说明',
          '公共服务平台餐厅',
          '收款方全称',
          '南京麒麟创智生活服务有限公司',
          '账单管理',
        ],
      ),
      recordedAt: DateTime(2026, 11, 10, 7, 41),
    );

    final draft = result.drafts.single;
    expect(draft.occurredAt, DateTime(2026, 11, 9, 12, 6, 14));
    expect(draft.timeExplicit, isTrue);
    expect(draft.accountHint, '花呗');
    expect(draft.counterparty, '南京麒麟创智生活服务有限公司');
    expect(draft.amountCents, 1500);
  });

  test('P-19b 独立等待收货账单详情截图没有原流水时创建主证据', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        pageKind: PageKind.detail,
        manualRecognition: true,
        lines: [
          '账单详情',
          '天猫',
          'ba**店',
          '-170.55',
          '等待确认收货',
          '焕新折扣',
          '-30.10',
          '支付时间',
          '2026-12-14 09:34:31',
          '付款方式',
          '工商银行储蓄卡(5590)',
        ],
      ),
      recordedAt: DateTime(2026, 12, 14, 11, 37),
    );

    expect(
      result.issues,
      isEmpty,
      reason: [for (final issue in result.issues) issue.message].join('；'),
    );
    final draft = result.drafts.single;
    expect(draft.amountCents, 17055);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.occurredAt, DateTime(2026, 12, 14, 9, 34, 31));
    expect(draft.enrichmentOnly, isFalse);
  });

  test('P-20 提现页按转账入账并采用创建时间', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
        lines: [
          '40元',
          '交易成功',
          '创建时间',
          '2026-11-07 13:32:07',
          '提现到',
          '中国工商银行（5590）***杰',
          '处理进度',
          '银行反馈已入账，如有疑问请联系银行客服',
        ],
      ),
      recordedAt: DateTime(2026, 11, 10, 7, 42),
    );

    final draft = result.drafts.single;
    expect(draft.occurredAt, DateTime(2026, 11, 7, 13, 32, 7));
    expect(draft.accountHint, '支付宝余额');
    expect(draft.flowHint, FlowHint.transfer);
  });

  test('P-21 收银台结果页的原价与立减不抢实付', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: [
          '完成',
          '杭州深度求索',
          '¥',
          '49.92',
          '付款成功',
          '回首页',
          '返回商家',
          '花呗',
          '支付成功￥49.92',
          '支付成功',
          '49.92',
          '￥50.00',
          '杭州深度求索',
          '交易方式',
          '遇财神立减',
          '花呗',
          '-￥0.08',
        ],
      ),
      recordedAt: DateTime(2026, 11, 10, 15, 27),
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 4992);
    expect(draft.accountHint, '花呗');
    expect(draft.direction, Direction.outflow);
  });

  test('P-22 货币符号与数字拆行时仍能读出金额', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥', '12.00', '商户全称：便利店'],
      ),
      recordedAt: t0,
    );

    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-35 OCR 成功词后的独立负数金额仍按支出金额识别', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        pageKind: PageKind.result,
        manualRecognition: true,
        lines: [
          '账单详情',
          '淘宝闪购',
          '-19.30',
          '交易成功',
          '支付时间 2026-12-12 20:05:07',
          '付款方式',
          '工商银行储蓄卡（5590）',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1930);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡（5590）');
    expect(draft.occurredAt, DateTime(2026, 12, 12, 20, 5, 7));
  });

  test('P-23 优惠行在前、减号金额在后时不参与金额候选', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['支付成功', '¥12.00', '订单金额', '¥15.00', '立减优惠', '-¥3.00', '返回商家'],
      ),
      recordedAt: t0,
    );

    expect(result.drafts.single.amountCents, 1200);
  });

  test('P-24 没有「付款方式」标签时按页面上的已知方式识别账户', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['支付成功', '¥12.00', '花呗', '商家订单号 2026111100001'],
      ),
      recordedAt: t0,
    );

    expect(result.drafts.single.accountHint, '花呗');
  });

  test('P-25 真机支付宝 1548.92 结果页：原价、立减与银行卡付款方式', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: [
          '完成',
          '完成',
          '回首页',
          '返回商家',
          '支付成功￥1548.92',
          '支付成功',
          '1548.92',
          '￥1549.00',
          '北京八斗学院',
          '付款方式',
          '遇财神立减',
          '工商银行储蓄卡(5590)',
          '-￥0.08',
        ],
      ),
      recordedAt: DateTime(2026, 11, 11, 20, 47),
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 154892);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
  });

  test('P-26 支付宝组合支付按第一个真实出资账户记账', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: [
          '支付成功',
          '¥ 47.40',
          '付款方式',
          '账户余额&支付宝小荷包(水电煤气（250）)',
          '收款方全称',
          '北京火山引擎科技有限公司',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.drafts.single.accountHint, '账户余额');
  });

  test('P-27 支付宝余额充值结果页是入账的资金转移，付款卡不算入账账户', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['充值成功', '¥5.00', '付款方式', '工商银行储蓄卡(5590)'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 500);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.flowHint, FlowHint.transfer);
    expect(flowKindOf(draft), FlowKind.transfer);
    expect(draft.counterparty, '工商银行储蓄卡(5590)');
  });

  test('P-28 充值成功页用「支付方式」标签与全角括号卡号也能识别', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['充值成功', '￥1.00', '支付方式     工商银行储蓄卡（5590）'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 100);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.flowHint, FlowHint.transfer);
    expect(draft.counterparty, '工商银行储蓄卡（5590）');
  });

  test('P-28b 充值结果页没有交易对方时，用付款卡补对方账户', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: [
          '回首页',
          '回首页',
          '完成',
          '充值成功￥1.00',
          '充值成功',
          '1.00',
          '付款方式',
          '工商银行储蓄卡(5590)',
        ],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.accountHint, '支付宝余额');
    expect(draft.direction, Direction.inflow);
    expect(draft.flowHint, FlowHint.transfer);
    expect(draft.counterparty, '工商银行储蓄卡(5590)');
    expect(draft.counterpartyExplicit, isTrue);
  });

  test('P-30 支付方式只写渠道时按默认占位账户登记', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
        lines: [
          '聚合收款',
          '付款成功',
          '¥',
          '100.00',
          '交易时间：',
          '2026-11-30 09:43:03',
          '支付方式：',
          '支付宝',
          '交易单号：',
          '100426113009430394631851',
        ],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.accountHint, '支付宝余额');
    expect(draft.accountInferred, isTrue);
    expect(draft.externalId, '100426113009430394631851');
  });

  test('P-30b 微信支付渠道名同样按默认占位账户登记', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _wechatActivity,
        lines: ['支付成功', '¥12.00', '支付方式', '微信支付'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.accountHint, '零钱');
    expect(draft.accountInferred, isTrue);
  });

  test('P-31 第三方收银台的支付宝渠道名按默认占位账户登记', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.sankuai.meituan',
        activity: 'com.meituan.android.hybridcashier.HybridCashierActivity',
        lines: ['支付方式', '支付宝', '支付成功', '¥37.00'],
      ),
      recordedAt: t0,
    );

    final draft = result.drafts.single;
    expect(draft.accountHint, '美团余额');
    expect(draft.accountInferred, isTrue);
  });

  test('P-32 手动页按来源提示选来源，仍只走通用解析', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        pageKind: PageKind.result,
        manualRecognition: true,
        sourceHint: '微信支付',
        lines: ['支付成功', '¥12.00', '付款方式', '零钱'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1200);
    expect(draft.accountHint, '零钱');
    expect(draft.description, '微信支付页面');
    expect(draft.channel, 'wechat');
  });

  test('P-33 手动页来源不明也解析金额、时间、单号和对方', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        pageKind: PageKind.result,
        manualRecognition: true,
        lines: [
          '支付成功',
          '¥12.00',
          '商户全称：便利店',
          '支付时间 2026-11-09 10:30:12',
          '交易单号 4200001234202611091234567890',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1200);
    expect(draft.counterparty, '便利店');
    expect(draft.counterpartyExplicit, isTrue);
    expect(draft.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
    expect(draft.timeExplicit, isTrue);
    expect(draft.externalId, '4200001234202611091234567890');
    expect(draft.accountHint, '待确认账户');
    expect(draft.accountInferred, isTrue);
    expect(draft.channel, 'manual');
  });

  test('P-36 手动分享的订单详情按实付金额识别，不要求成功词', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        lines: [
          '打包中',
          '天然呆官方旗舰店 抖音旗舰',
          '¥12.99',
          '申请退款',
          '实付',
          '¥12.99',
          '订单编号',
          '6920624344693550226｜复制',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1299);
    expect(draft.externalId, '6920624344693550226');
  });

  test('P-37 手动分享只有唯一货币金额时也可识别', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        lines: ['订单详情', '¥8.60', '订单编号 1234567890'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    expect(result.drafts.single.amountCents, 860);
  });

  test('P-38 手动分享没有金额时报错，金额不唯一时保留候选不猜', () {
    final missing = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        lines: ['打包中', '订单编号', '6920624344693550226'],
      ),
      recordedAt: t0,
    );
    final ambiguous = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        lines: ['商品 ¥12.99', '合计 ¥15.00'],
      ),
      recordedAt: t0,
    );

    expect(missing.drafts, isEmpty);
    expect(missing.issues.single.message, contains('未识别到金额'));
    expect(ambiguous.issues, isEmpty);
    final draft = ambiguous.drafts.single;
    expect(draft.amountCents, 0);
    expect(draft.amountCandidatesCents, [1299, 1500]);
    expect(draft.needsAmountChoice, isTrue);
  });

  test('P-42 压缩上下文锚定支付宝成功页金额，推荐位金额不参与', () {
    final withoutSuccessWord = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        manualRecognition: true,
        sourceHint: '支付宝',
        lines: [
          '22:30',
          '回首页',
          '¥9.80',
          '懒猫社长中海国际店',
          '¥9.80',
          '付款方式',
          '工商银行储蓄卡（5590）',
          '支金豆+100',
          '里程币+20',
          '键领',
          '支付有礼',
          '即将过期',
          '下笔碰一下支付可减',
          '0.08元',
          '去查看',
          '还有1个红包待使用',
          '大猫',
          '鲜朗宠物家用禽肉猫粮低.',
          '支付最高减8元',
          '包邮 先用后…',
          '去看看',
          '广告',
          '附近神券',
          '抢更多优惠 00：53.9',
          'JC钱大妈',
          '钱大妈',
          '｜100元代金券全场任选-',
          '¥100',
          '钱大妈年终狂欢',
          '代金券・全品可用',
          '◎ 152m 步行3分钟',
          '过期退随时退',
          '¥90（',
          '←团购神券减5元',
          '完成',
        ],
      ),
      recordedAt: t0,
    );
    final withSuccessWord = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        sourceHint: '支付宝',
        lines: [
          '22:31',
          '回首页',
          '♥ 支付成功',
          '¥9.80',
          '懒猫社长中海国际店',
          '¥9.80',
          '付款方式',
          '工商银行储蓄卡（5590）',
          '支付有礼',
          '下笔碰一下支付可减',
          '0.08元',
          '支付最高减8元',
          '¥100',
          '¥90（',
          '←团购神券减5元',
          '完成',
        ],
      ),
      recordedAt: t0,
    );

    expect(withoutSuccessWord.issues, isEmpty);
    expect(withoutSuccessWord.drafts.single.amountCents, 980);
    expect(withoutSuccessWord.drafts.single.amountCandidatesCents, isEmpty);
    expect(withSuccessWord.issues, isEmpty);
    expect(withSuccessWord.drafts.single.amountCents, 980);
    expect(withSuccessWord.drafts.single.amountCandidatesCents, isEmpty);
  });

  test('P-41 支付宝公交详情按头部实付记账，订单金额不参与候选', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        manualRecognition: true,
        sourceHint: '支付宝',
        lines: [
          '账单详情',
          '全部账单',
          '南京交通一卡通有限公司',
          '-1.80',
          '交易成功',
          '订单金额',
          '2.00',
          '现金抵价券',
          '-0.20',
          '支付时间',
          '2026-12-18 08:23:54',
          '付款方式',
          '工商银行储蓄卡（5590）',
          '收款方全称',
          '南京交通一卡通有限公司',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    // 头部的 -1.80 是实付，下面的「订单金额 2.00」是原价明细，不再让用户选。
    expect(draft.amountCents, 180);
    expect(draft.amountCandidatesCents, isEmpty);
    expect(draft.needsAmountChoice, isFalse);
    expect(draft.counterparty, '南京交通一卡通有限公司');
    expect(draft.accountHint, '工商银行储蓄卡（5590）');
  });

  test('P-41b 真机样本：公交「扣费解读」页头部 -1.90 与订单金额 2.00 并存取实付', () {
    // 2026-12-21 07:11 快捷指令提交的整页文字，当时识别成金额待选。
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        manualRecognition: true,
        sourceHint: '支付宝',
        lines: [
          '07:11',
          '• 扣费解读',
          '南京交通一卡通有限公司',
          '-1.90',
          '交易成功',
          '订单金额',
          '2.00',
          '红包',
          '-0.10',
          '支付时间',
          '2026-12-07 08:14:41',
          '付款方式',
          '工商银行储蓄卡（5590）＞',
          '查看扣款顺序',
          '商品说明',
          '公交-南京公交718路（票价：2.0元）-车号［1',
          '39032］ 2026-12-07 08:14:37',
          '乘车时间',
          '2026-12-07 08:14:37',
          '收款方全称',
          '南京交通一卡通有限公司',
          '账单分类',
          '交通出行＞',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 190);
    expect(draft.amountCandidatesCents, isEmpty);
    expect(draft.needsAmountChoice, isFalse);
    expect(draft.occurredAt, DateTime(2026, 12, 7, 8, 14, 41));
    expect(draft.counterparty, '南京交通一卡通有限公司');
  });

  test('P-41c 真机样本：碰一下立减页头部 -17.10 与订单金额 18.00 并存取实付', () {
    // 2026-12-21 07:12 快捷指令提交的整页文字，当时识别成金额待选。
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        manualRecognition: true,
        sourceHint: '支付宝',
        lines: [
          '07:12',
          '账单详情',
          '懒猫社长中海国际店',
          '-17.10',
          '交易成功',
          '订单金额',
          '18.00',
          '碰一下立减',
          '-0.90',
          '支付时间',
          '2026-12-06 10:18:30',
          '付款方式',
          '工商银行储蓄卡（5590）＞',
          '查看扣款顺序',
          '商品说明',
          '2000471924979977',
          '收款方全称',
          '**星（个人）',
          '账单分类',
          '日用百货＞',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1710);
    expect(draft.amountCandidatesCents, isEmpty);
    expect(draft.needsAmountChoice, isFalse);
    expect(draft.occurredAt, DateTime(2026, 12, 6, 10, 18, 30));
  });

  test('P-39 手动分享优惠与实付同一行时按实付记账', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        lines: [
          '19:14イ',
          '〈商家正在备餐',
          '预计 19:29-19:44',
          '闪购 猛味·老成都炸拌菜 ＞',
          '闪购准时达',
          '共1件',
          '价格明细～',
          '总优惠￥9.4实付￥21.8',
          '备注',
          '订单号',
          '8094140409748444434|复制',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 2180);
    expect(draft.externalId, '8094140409748444434');
  });

  test('P-40 手动分享饿了么订单页独立实付行按实付记账', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.share',
        manualRecognition: true,
        lines: [
          '19:03イ',
          '商家正在备餐＞',
          '预计19:44-19:59',
          '闪购 食夫指・手撕烤鸭（南京马群店）>',
          '闪购准时达',
          '共1件',
          '价格明细～',
          '实付¥16.7',
          '备注',
          '订单号',
          '8094140408758654393|复制',
        ],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 1670);
    expect(draft.externalId, '8094140408758654393');
  });

  test('P-34 手动转账详情不需要支付成功词', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'ios.manual',
        activity: 'ios.shortcut',
        pageKind: PageKind.transferDetail,
        manualRecognition: true,
        sourceHint: 'wechat',
        lines: ['转账给 小王', '¥8.88', '转账时间 2026-11-09 10:30:12'],
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.amountCents, 888);
    expect(draft.direction, Direction.outflow);
    expect(draft.counterparty, '小王');
    expect(draft.counterpartyExplicit, isTrue);
    expect(draft.occurredAt, DateTime(2026, 11, 9, 10, 30, 12));
    expect(draft.accountHint, '零钱');
  });

  test('P-29 未在 page_rules 登记的来源直接拒绝', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.CashierActivity',
        lines: ['支付成功', '¥1.00'],
      ),
      recordedAt: t0,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('不支持的页面来源'));
  });
}
