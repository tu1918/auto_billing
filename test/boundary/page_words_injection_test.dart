import 'package:flowledger/domain/parser/page_rules.dart';
import 'package:flowledger/infra/capture/page_words_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('注入给 Kotlin 的规则就是 page_rules.dart 这一份', () async {
    const channel = MethodChannel('flowledger/capture');
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          seen = call;
          return null;
        });

    await const PageWordsChannel(channel: channel).inject();

    expect(seen?.method, 'injectPageWords');
    final args = seen!.arguments as Map;
    expect(args['version'], PageWordsChannel.version);
    expect(args['prompts'], pagePrompts);
    expect(args['privacy'], pagePrivacyWords);
    expect(args['historyActivity'], pageHistoryActivityPattern);

    final sources = (args['sources'] as List).cast<Map>();
    expect(
      sources.map((source) => source['package']),
      pageSources.map((source) => source.packageName),
    );
    expect(sources.first['hints'], contains('.wallet.'));
    final alipay = sources.firstWhere(
      (source) => source['package'] == 'com.eg.android.AlipayGphone',
    );
    expect(alipay['blocked'], contains('alipaylogin'));
    final douyin = sources.firstWhere(
      (source) => source['package'] == 'com.ss.android.ugc.aweme',
    );
    expect(douyin['hints'], contains('BulletContainerActivity'));
    expect(douyin['label'], '抖音支付');

    // 消费平台先整包放行，只靠提示词 + 数字粗筛；拿到样本后再收窄。
    final meituan = sources.firstWhere(
      (source) => source['package'] == 'com.sankuai.meituan',
    );
    expect(meituan['label'], '美团');
    expect(meituan['allowAny'], isTrue);
    expect(meituan['hints'], isEmpty);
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
    expect(broad.matchesActivity('com.meituan.msc.modules.container.MSCActivity'), isTrue);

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
