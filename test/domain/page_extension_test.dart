import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/model/payment_method.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_extension_parser.dart';
import 'package:flowledger/domain/parser/payment_page.dart';

final t0 = DateTime(2026, 11, 10, 12);

List<PageExtension> builtins() => [
  for (final file in Directory('assets/pages').listSync().whereType<File>())
    PageExtension.fromJsonString(file.readAsStringSync()),
];

PaymentPageText alipayPage(
  List<String> lines, {
  String? orderId,
  String activity = 'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
}) => PaymentPageText(
  packageName: 'com.eg.android.AlipayGphone',
  activity: activity,
  lines: lines,
  orderId: orderId,
);

PaymentPageText douyinPage(
  List<String> lines, {
  String activity =
      'com.ss.android.ugc.aweme.bullet.ui.BulletContainerActivity',
}) => PaymentPageText(
  packageName: 'com.ss.android.ugc.aweme',
  activity: activity,
  lines: lines,
);

void main() {
  test('X-01 内置适配文件全部通过校验', () {
    final extensions = builtins();
    expect(extensions.map((item) => item.id).toSet(), {
      'alipay.transfer',
      'alipay.withdraw',
      'alipay.cashier',
      'alipay.bill_detail',
      'douyin.bill_detail',
      'wechat.transfer_in',
      'wechat.transfer_out',
      'wechat.luckymoney_in',
      'wechat.appbrand_bill_detail',
      'wechat.wallet_bill_detail',
    });
  });

  test('X-01b 真机 OCR 转账收款页：己/已 误识仍按收款时间入账', () {
    // 无障碍读不到微信自绘页，这几行来自截图 OCR 原文（含「己」「余額」等误字）。
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        lines: [
          '你己收款,资全已存入零钱',
          '1.00',
          '零钱余額',
          '转账时间',
          '2026年11月14日 09:47:46',
          '收款时间',
          '2026年11月14日 09:47:54',
          '账单详情',
        ],
      ),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 100);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '零钱');
    expect(draft.description, '微信转账');
    expect(draft.occurredAt, DateTime(2026, 11, 14, 9, 47, 46));
  });

  test('X-01c 真机 OCR 红包收款页：已存入零钱才算入账', () {
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.plugin.luckymoney.ui.LuckyMoneyNewDetailUI',
        lines: [
          '8我也要制作',
          '|封面由个人制作',
          '方晶的红包',
          '恭喜发财,大吉大利',
          '1.00',
          '已存入零钱,可直接转账〉',
          '回复表精到聊天',
        ],
      ),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 100);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '零钱');
    expect(draft.counterparty, '方晶');
    expect(draft.description, '微信红包');
    expect(draft.timeExplicit, isFalse);
  });

  test('X-01d 真机 OCR 转账出账页：转账给 XX 取昵称，固定支出', () {
    // 出账页与收款页同一个 Activity，靠「转账给」区分；昵称没有标签，只能整行正则取。
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        lines: ['转账给 方晶', '1.00', '零钱', '转账时间', '2026年11月14日 10:05:21', '账单详情'],
      ),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 100);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '零钱');
    expect(draft.counterparty, '方晶');
    expect(draft.description, '微信转账');
    expect(draft.occurredAt, DateTime(2026, 11, 14, 10, 5, 21));
  });

  test('X-02 真机转账成功页：收款方式算入账，打码账号是对方', () {
    final result = parseWithPageExtension(
      alipayPage([
        '返回',
        '账单详情',
        '5元',
        '转账成功',
        '创建时间',
        '2026-11-07 19:34:29',
        '收款方式',
        '账户余额',
        '转账备注',
        '淘宝评价奖励',
        '更多',
        '账单管理',
        '计入收支',
        '开关',
        't*********5',
        '2026-11-07 19:34:29',
        '淘宝评价奖励',
        '账单分类',
        '转账红包',
      ]),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 500);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '账户余额');
    expect(draft.counterparty, 't*********5');
    expect(draft.description, '淘宝评价奖励');
    expect(draft.occurredAt, DateTime(2026, 11, 7, 19, 34, 29));
    expect(draft.layer, PaymentLayer.payment);
  });

  test('X-03 真机提现页：提现到的银行是对方，按资金转移入账', () {
    final result = parseWithPageExtension(
      alipayPage([
        '返回',
        '40元',
        '交易成功',
        '创建时间',
        '2026-11-07 13:32:07',
        '提现到',
        '中国工商银行（5590）***杰',
        '处理进度',
        '银行反馈已入账，如有疑问请联系银行客服',
        '提现说明',
        '实时提现',
      ]),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 4000);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.counterparty, '中国工商银行（5590）***杰');
    expect(draft.flowHint, FlowHint.transfer);
    expect(draft.occurredAt, DateTime(2026, 11, 7, 13, 32, 7));
  });

  test('X-04 真机收银台成功页：原价与立减不抢实付，商户在付款方式前一行', () {
    final result = parseWithPageExtension(
      alipayPage([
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
      ], activity: 'com.alipay.android.msp.ui.views.MspContainerActivity'),
      builtins(),
      recordedAt: DateTime(2026, 11, 11, 20, 47),
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 154892);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.counterparty, '北京八斗学院');
    expect(draft.direction, Direction.outflow);
  });

  test('X-05 真机账单详情页：商品说明与收款方全称', () {
    final result = parseWithPageExtension(
      alipayPage([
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
        '收单机构',
        '拉卡拉支付股份有限公司',
        '收款方全称',
        '南京麒麟创智生活服务有限公司',
        '账单分类',
        '餐饮美食',
      ]),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 1500);
    expect(draft.accountHint, '花呗');
    expect(draft.counterparty, '南京麒麟创智生活服务有限公司');
    expect(draft.description, '公共服务平台餐厅');
  });

  test('X-05b 扩展解析的支付方式只写渠道时按默认占位账户登记', () {
    final result = parseWithPageExtension(
      alipayPage(['转账成功', '转账金额 100.00', '支付方式', '支付宝', '收款人', '杭州深度求索']),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.accountHint, '支付宝余额');
    expect(draft.accountInferred, isTrue);
  });

  test('X-05c 扩展结果页缺少付款方式时使用最近一次付款方式观察', () {
    final result = parseWithPageExtension(
      PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: const ['支付成功', '支付金额 89.90 元', '收款方 便利店'],
        paymentMethodHint: PaymentMethodObservation(
          platform: PaymentMethodPlatform.alipay,
          method: '招商银行信用卡(8388)',
          occurredAt: t0,
          packageName: 'com.eg.android.AlipayGphone',
          activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        ),
      ),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.accountHint, '招商银行信用卡(8388)');
    // 用户亲自选的付款方式，支付成功直接应用。
    expect(draft.accountInferred, isFalse);
    expect(result.paymentOutcome?.outcome, PaymentOutcome.success);
  });

  test('X-06 同一页命中多份扩展时高优先级生效', () {
    final result = parseWithPageExtension(
      alipayPage([
        '返回',
        '账单详情',
        '40元',
        '交易成功',
        '创建时间',
        '2026-11-07 13:32:07',
        '提现到',
        '中国工商银行（5590）***杰',
        '提现说明',
        '实时提现',
      ]),
      builtins(),
      recordedAt: t0,
    );

    expect(result!.drafts.single.flowHint, FlowHint.transfer);
    expect(result.drafts.single.counterparty, '中国工商银行（5590）***杰');
  });

  test('X-07 首页消息卡片不命中任何扩展，退回通用解析', () {
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.eg.android.AlipayGphone.AlipayLogin',
        lines: ['首页', '南京麒麟创智生活服务有限公司', '付款成功￥15.00'],
      ),
      builtins(),
      recordedAt: t0,
    );
    expect(result, isNull);
  });

  test('X-08 未知字段与非法枚举整份拒绝', () {
    final base = builtins().first.toJson();
    expect(
      () => PageExtension.fromJson({...base, 'extra': 1}),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({...base, 'schema': 2}),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'direction': {'fixed': 'sideways'},
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({...base, 'successWords': <String>[]}),
      throwsA(isA<PageExtensionError>()),
    );
  });

  test('X-08c 金额正则导入期编译且必须且只能有一个捕获金额的分组', () {
    final base = builtins().first.toJson();
    final amount = (base['amount'] as Map).cast<String, Object?>();
    final validPattern = r'实付款\s*[:：]?\s*¥?([0-9]+(?:\.[0-9]{1,2})?)';

    expect(
      () => PageExtension.fromJson({
        ...base,
        'amount': {
          ...amount,
          'regex': ['支付成功'],
        },
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'amount': {
          ...amount,
          'regex': [r'实付(款?)([0-9]+)'],
        },
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'amount': {
          ...amount,
          'regex': ['('],
        },
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'amount': {
          ...amount,
          'regex': [r'([0-9]+)+'],
        },
      }),
      throwsA(isA<PageExtensionError>()),
    );

    final valid = PageExtension.fromJson({
      ...base,
      'amount': {
        ...amount,
        'regex': [validPattern],
      },
    });
    expect(valid.amount.regex.single.source, validPattern);
    expect(
      valid.amount.regex.single.pattern.hasMatch('实付款¥12.00'),
      isTrue,
      reason: '正则在加载规则时已经编译，解析页面时直接复用',
    );
    expect((valid.toJson()['amount'] as Map)['regex'], [validPattern]);
  });

  test('X-41 页面金额正则在压缩文本上跨行取数且不回退通用规则', () {
    final extension = PageExtension.fromJsonString(r"""
{
  "schema": 1,
  "id": "demo.amount_regex",
  "name": "示例金额正则",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "amount": {
    "regex": ["实付款\\s*[:：]?\\s*¥?([0-9]+(?:\\.[0-9]{1,2})?)"],
    "labels": ["支付金额"]
  },
  "account": { "default": "示例余额" }
}
""");

    final recognized = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.ui.ResultActivity',
        lines: ['支付成功', '实付款', '¥ 12.00', '优惠券 ¥100.00'],
      ),
      [extension],
      recordedAt: t0,
    );
    final missed = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.ui.ResultActivity',
        lines: ['支付成功', '支付金额 12.00', '优惠券 ¥100.00'],
      ),
      [extension],
      recordedAt: t0,
    );

    expect(recognized!.drafts.single.amountCents, 1200);
    expect(recognized.drafts.single.amountCandidatesCents, isEmpty);
    expect(missed!.drafts, isEmpty);
    expect(missed.issues.single.message, '未识别到金额');
  });

  test('X-41b 压缩文本保留行边界，不会跨行拼出金额锚点', () {
    final extension = PageExtension.fromJsonString(r"""
{
  "schema": 1,
  "id": "demo.amount_regex_boundary",
  "name": "金额锚点边界",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "amount": {
    "regex": ["交易金额\\s*[:：]?\\s*¥?([0-9]+(?:\\.[0-9]{1,2})?)"]
  },
  "account": { "default": "示例余额" }
}
""");

    CsvParseResult parse(List<String> lines) => parseWithPageExtension(
      PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.ui.ResultActivity',
        lines: lines,
      ),
      [extension],
      recordedAt: t0,
    )!;

    final synthesized = parse(const ['支付成功', '交易', '金额', '¥12.00']);
    final anchored = parse(const ['支付成功', '交易金额', '¥12.00']);

    expect(synthesized.drafts, isEmpty);
    expect(synthesized.issues.single.message, '未识别到金额');
    expect(anchored.drafts.single.amountCents, 1200);
  });

  test('X-42 支付宝收银台金额正则跨行锚定并忽略推荐位金额', () {
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.eg.android.AlipayGphone',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: [
          '22:30',
          '回首页',
          '支付成功',
          '¥9.80',
          '懒猫社长中海国际店',
          '¥9.80',
          '付款方式',
          '工商银行储蓄卡（5590）',
          '支付有礼',
          '0.08元',
          '支付最高减8元',
          '¥100',
        ],
      ),
      builtins(),
      recordedAt: t0,
    );

    expect(result!.drafts.single.amountCents, 980);
    expect(result.drafts.single.amountCandidatesCents, isEmpty);
  });

  test('X-08b 对方正则导入期校验：无效语法与嵌套量词拒绝', () {
    final base = builtins().first.toJson();
    final counterparty = (base['counterparty'] as Map).cast<String, Object?>();

    expect(
      () => PageExtension.fromJson({
        ...base,
        'counterparty': {
          ...counterparty,
          'regex': ['('],
        },
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'counterparty': {
          ...counterparty,
          'regex': ['(a+)+'],
        },
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'counterparty': {
          ...counterparty,
          'regex': [r'^(.+)的红包$'],
        },
      }),
      returnsNormally,
    );
  });

  test('X-09 扩展 JSON 可以往返序列化', () {
    for (final extension in builtins()) {
      final again = PageExtension.fromJson(extension.toJson());
      expect(again.id, extension.id);
      expect(again.priority, extension.priority);
      expect(again.successWords, extension.successWords);
    }
  });

  test('X-10 抖音账单详情：带符号大金额、商户在金额上一行、商品订单当说明', () {
    final result = parseWithPageExtension(
      douyinPage([
        '丞心·美学(中海店)',
        '-19.88',
        '免单奖励下单后抽免单',
        '点击展开',
        '商品订单',
        '周一至周四可用 精剪➕洗吹+造型',
        '返回 按钮',
        '删除',
        '支付成功',
        '抖音支付优惠￥0.02',
        '支付时间2026-11-09 17:38:42',
        '支付方式抖音月付',
        '月付账单信息11月11日券使用后计入月付账单',
        '抖音支付积分积分2日未领取已过期',
        '申请电子交易凭证',
        '规则',
        '商户单号1116729012703738062',
        '交易单号2001022611090706723122969474',
        '已过期，下单后24小时内可抽',
        '恭喜你，有机会获得16元支付红包',
      ]),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 1988);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '抖音月付');
    expect(draft.counterparty, '丞心·美学(中海店)');
    expect(draft.description, '周一至周四可用 精剪➕洗吹+造型');
    expect(draft.occurredAt, DateTime(2026, 11, 9, 17, 38, 42));
    expect(draft.externalId, '2001022611090706723122969474');
    expect(draft.layer, PaymentLayer.payment);
    expect(draft.channel, 'douyin');
  });

  test('X-11 抖音非账单页不命中扩展', () {
    final result = parseWithPageExtension(
      douyinPage([
        '推荐',
        '关注',
        '支付成功￥1.00',
      ], activity: 'com.ss.android.ugc.aweme.main.MainActivity'),
      builtins(),
      recordedAt: t0,
    );
    expect(result, isNull);
  });

  test('X-12 省略可选对象时使用默认规则', () {
    final json = builtins().first.toJson()
      ..remove('amount')
      ..remove('direction')
      ..remove('counterparty')
      ..remove('description')
      ..remove('time')
      ..remove('orderId')
      ..remove('flow')
      ..remove('output');

    final extension = PageExtension.fromJson(json);
    expect(extension.amount.labels, isEmpty);
    expect(extension.direction.fixed, Direction.outflow);
    expect(extension.layer, PaymentLayer.payment);
    expect(extension.channel, isNull);
  });

  test('X-13 未登记包名的适配文件自己决定页面是否解析', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.cashier",
  "name": "示例收银台",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "amount": { "labels": ["实付款"] },
  "account": { "default": "示例余额" },
  "counterparty": { "labels": ["收款方"] },
  "description": { "fallback": "示例支付" },
  "output": { "channel": "example" }
}
''');

    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.ui.ResultActivity',
        lines: ['支付成功', '实付款 12.00', '收款方 示例商户'],
      ),
      [extension],
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.accountHint, '示例余额');
    expect(draft.counterparty, '示例商户');
    expect(draft.direction, Direction.outflow);
    expect(draft.channel, 'example');
  });

  test('X-14 适配文件点名的 Activity 优先于历史页正则', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.bill_detail",
  "name": "示例账单详情",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["BillDetailActivity"],
    "anyLineContains": ["交易成功"]
  },
  "successWords": ["交易成功"],
  "amount": { "labels": ["交易金额"] },
  "account": { "default": "示例余额" }
}
''');

    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.ui.BillDetailActivity',
        lines: ['交易成功', '交易金额 8.00'],
      ),
      [extension],
      recordedAt: t0,
    );

    expect(result!.drafts.single.amountCents, 800);
  });

  test('X-16 重复判断按页面匹配条件，不按 id 或文件名', () {
    final extensions = builtins();
    final transferIn = extensions.firstWhere(
      (item) => item.id == 'wechat.transfer_in',
    );
    final transferOut = extensions.firstWhere(
      (item) => item.id == 'wechat.transfer_out',
    );
    final transferInCopy = PageExtension.fromJsonString(
      jsonEncode(transferIn.toJson()),
    );

    expect(transferIn.match.targetsSamePage(transferInCopy.match), isTrue);
    expect(transferIn.match.targetsSamePage(transferOut.match), isFalse);
  });

  test('X-17 真机 OCR 小程序交易详情：整行标签值在同一行', () {
    // 美团小程序的微信支付详情页：无障碍树只有 1 个节点，这段来自截图 OCR。
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.plugin.appbrand.ui.AppBrandPluginUI',
        lines: [
          '服务',
          '交易详情',
          '-79.00',
          '美团',
          '当前状态 支付成功',
          '支付时间 2026年11月16日 20:40:38',
          '商品 Meituan-毛茸茸·宠动园',
          '商户全称 南京市江宁区宠宠宠物店（个体工商户）',
          '收单机构 北京钱袋宝支付技术有限公司',
          '支付方式 工商银行储蓄卡(5590)',
          '交易单号 4500000515202611166586307577',
          '商户单号 0461368606988525304007503',
          '交易服务',
        ],
      ),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 7900);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.counterparty, '南京市江宁区宠宠宠物店（个体工商户）');
    expect(draft.description, 'Meituan-毛茸茸·宠动园');
    expect(draft.occurredAt, DateTime(2026, 11, 16, 20, 40, 38));
    expect(draft.externalId, '4500000515202611166586307577');
    expect(draft.flowHint, FlowHint.none);
  });

  test('X-18 真机 OCR 小程序交易详情：标签与值被拆成两行', () {
    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.plugin.appbrand.ui.AppBrandPluginUI',
        lines: [
          '服务',
          '交易详情',
          '-79.00',
          '美团',
          '当前状态',
          '支付成功',
          '支付时间',
          '2026年11月16日 20:40:38',
          '商品',
          'Meituan-毛茸茸·宠动园',
          '商户全称',
          '南京市江宁区宠宠宠物店',
          '（个体工商户）',
          '收单机构',
          '北京钱袋宝支付技术有限公司',
          '支付方式',
          '工商银行储蓄卡(5590)',
          '交易单号',
          '4500000515202611166586307577',
          '商户单号',
          '0461368606988525304007503',
        ],
      ),
      builtins(),
      recordedAt: t0,
    );

    final draft = result!.drafts.single;
    expect(draft.amountCents, 7900);
    expect(draft.accountHint, '工商银行储蓄卡(5590)');
    expect(draft.counterparty, '南京市江宁区宠宠宠物店');
    expect(draft.externalId, '4500000515202611166586307577');
  });

  test('X-19 适配文件可以声明 OCR Activity，并随 JSON 往返', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.ocr",
  "name": "示例 OCR 页",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "ocrActivityContains": ["BlankTreeActivity"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');

    expect(extension.match.ocrActivityContains, ['BlankTreeActivity']);
    final copy = PageExtension.fromJsonString(jsonEncode(extension.toJson()));
    expect(copy.match.ocrActivityContains, ['BlankTreeActivity']);
  });

  test('X-15 页面仍受适配文件的匹配条件约束', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.cashier",
  "name": "示例收银台",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');

    final result = parseWithPageExtension(
      const PaymentPageText(
        packageName: 'com.example.pay',
        activity: 'com.example.pay.ui.ResultActivity',
        lines: ['订单列表', '共 3 笔', '实付款 12.00'],
      ),
      [extension],
      recordedAt: t0,
    );

    expect(result, isNull);
    expect(
      parsePaymentPage(
        const PaymentPageText(
          packageName: 'com.example.pay',
          activity: 'com.example.pay.ui.ResultActivity',
          lines: ['支付成功', '实付款 12.00'],
        ),
        recordedAt: t0,
      ).issues.single.message,
      contains('不支持的页面来源'),
    );
  });

  test('X-40 appName 可选，写入展示名并 round-trip', () {
    final withName = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.app",
  "name": "示例页面",
  "appName": "示例应用",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    expect(withName.appName, '示例应用');
    expect(withName.toJson()['appName'], '示例应用');

    final without = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.noapp",
  "name": "无应用名",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    expect(without.appName, isNull);
    expect(without.toJson().containsKey('appName'), isFalse);
  });

  test('X-41 appName 不是字符串或过长时整份拒绝', () {
    String json(String appName) =>
        '''
{
  "schema": 1,
  "id": "demo.bad",
  "name": "坏应用名",
  "appName": $appName,
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''';
    expect(
      () => PageExtension.fromJsonString(json('123')),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJsonString(json('"${'长' * 129}"')),
      throwsA(isA<PageExtensionError>()),
    );
  });
}
