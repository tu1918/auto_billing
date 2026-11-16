import 'dart:io';

import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_rules.dart';
import 'package:flowledger/infra/capture/page_words_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

PageExtension _demo() => PageExtension.fromJsonString('''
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
  "account": { "default": "示例余额" },
  "direction": { "fixed": "outflow" }
}
''');

PageExtension _transfer() => PageExtension.fromJsonString(
  File('assets/pages/alipay_transfer.json').readAsStringSync(),
);

PageExtension _blankTree() => PageExtension.fromJsonString('''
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flowledger/capture');
  final calls = <Map<Object?, Object?>>[];

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'injectPageWords') {
            calls.add((call.arguments as Map).cast<Object?, Object?>());
          }
          return null;
        });
  });

  List<Map<Object?, Object?>> sourcesOf(Map<Object?, Object?> args) =>
      (args['sources'] as List).cast<Map<Object?, Object?>>();

  Map<Object?, Object?> sourceOf(
    List<Map<Object?, Object?>> sources,
    String packageName,
  ) => sources.firstWhere((source) => source['package'] == packageName);

  test('没有适配文件时，注入的就是 page_rules.dart 这一份', () async {
    calls.clear();
    await const PageWordsChannel(channel: channel).inject();

    final args = calls.single;
    expect(args['version'], PageWordsChannel.version);
    expect(args['prompts'], pagePrompts);
    expect(args['privacy'], pagePrivacyWords);
    expect(args['historyActivity'], pageHistoryActivityPattern);

    final sources = sourcesOf(args);
    expect(
      sources.map((source) => source['package']),
      pageSources.map((source) => source.packageName),
    );
    expect(sources.first['hints'], contains('.wallet.'));
    final alipay = sourceOf(sources, 'com.eg.android.AlipayGphone');
    expect(alipay['blocked'], contains('alipaylogin'));
    final douyin = sourceOf(sources, 'com.ss.android.ugc.aweme');
    expect(douyin['hints'], contains('BulletContainerActivity'));
    expect(douyin['label'], '抖音支付');
    expect(sourceOf(sources, 'com.sankuai.meituan')['allowAny'], isTrue);

    for (final source in sources) {
      expect(source['explicit'], isEmpty);
    }
  });

  test('适配文件声明的包与 Activity 直接进粗筛，不要求在 page_rules 登记', () async {
    calls.clear();
    await const PageWordsChannel(channel: channel)
        .inject(extensions: [_demo()]);

    final args = calls.single;
    expect(args['prompts'], contains('支付成功'));

    final sources = sourcesOf(args);
    final demo = sourceOf(sources, 'com.example.pay');
    expect(demo['label'], '示例收银台');
    expect(demo['hints'], ['ResultActivity']);
    expect(demo['explicit'], ['ResultActivity']);
    expect(demo['allowAny'], isFalse);
    expect(demo['blocked'], isEmpty);
  });

  test('已登记包名的适配文件 Activity 并入原来源，并允许绕过历史页正则', () async {
    calls.clear();
    await const PageWordsChannel(channel: channel)
        .inject(extensions: [_transfer()]);

    final sources = sourcesOf(calls.single);
    final alipay = sourceOf(sources, 'com.eg.android.AlipayGphone');
    expect(alipay['allowAny'], isFalse);
    expect(alipay['blocked'], contains('alipaylogin'));
    expect(
      alipay['explicit'],
      containsAll(<String>[
        'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
        'com.alipay.android.msp.ui.views.MspContainerActivity',
      ]),
    );
    expect(
      alipay['hints'],
      containsAll(<String>[
        'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
        'com.alipay.android.msp.ui.views.MspContainerActivity',
      ]),
    );
  });

  test('适配文件声明的 OCR Activity 进 ocrGated，不是无条件 OCR', () async {
    calls.clear();
    await const PageWordsChannel(channel: channel)
        .inject(extensions: [_blankTree()]);

    final demo = sourceOf(sourcesOf(calls.single), 'com.example.pay');
    expect(demo['ocr'], isEmpty);
    expect(demo['ocrGated'], ['BlankTreeActivity']);
    // OCR 结果要过粗筛，Activity 放行不能比解析条件更窄。
    expect(
      demo['hints'],
      containsAll(<String>['ResultActivity', 'BlankTreeActivity']),
    );
    expect(
      demo['explicit'],
      containsAll(<String>['ResultActivity', 'BlankTreeActivity']),
    );
  });

  test('已登记包的 OCR 声明只加门控列表，内置无条件 OCR 保留', () async {
    calls.clear();
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "wechat.demo_blank_tree",
  "name": "微信空树页",
  "priority": 100,
  "match": {
    "package": "com.tencent.mm",
    "activityContains": ["BlankTreeActivity"],
    "ocrActivityContains": ["BlankTreeActivity"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "零钱" }
}
''');
    await const PageWordsChannel(channel: channel)
        .inject(extensions: [extension]);

    final wechat = sourceOf(sourcesOf(calls.single), 'com.tencent.mm');
    expect(
      wechat['ocr'],
      containsAll(<String>['.remittance.', '.luckymoney.']),
    );
    expect(wechat['ocrGated'], ['BlankTreeActivity']);
  });

  test('新来源只要登记 package 与 Activity 规则就能匹配', () {
    const source = PageSource(
      packageName: 'com.example.pay',
      channel: '示例支付',
      label: '示例支付',
      defaultAccount: '示例余额',
      activityHints: ['com.example.pay'],
    );

    expect(source.matchesActivity('com.example.pay.AnyActivity'), isTrue);
    expect(source.matchesActivity('com.other.pay.AnyActivity'), isFalse);

    // 没有 Activity 样本的平台整包放行，只靠提示词 + 数字粗筛。
    const broad = PageSource(
      packageName: 'com.sankuai.meituan',
      channel: '美团',
      label: '美团',
      defaultAccount: '美团余额',
      allowAnyActivity: true,
    );
    expect(
      broad.matchesActivity('com.meituan.msc.modules.container.MSCActivity'),
      isTrue,
    );

    const blocked = PageSource(
      packageName: 'com.example.pay',
      channel: '示例支付',
      label: '示例支付',
      defaultAccount: '示例余额',
      blockedActivityHints: ['home'],
    );

    expect(blocked.matchesActivity('com.example.pay.HomeActivity'), isFalse);
  });

  test('充值成功在提示词里，且提示词不重复', () {
    expect(pagePrompts, contains('充值成功'));
    expect(pagePrompts.toSet().length, pagePrompts.length);
    expect(pagePrompts.every((word) => word.trim().isNotEmpty), isTrue);
    expect(pagePrivacyWords, isNotEmpty);
  });
}
