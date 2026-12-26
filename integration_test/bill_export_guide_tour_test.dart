// 导入账单页与微信 / 支付宝导出账单指引的模拟器验收。
//
// 每到取景点写 <Documents>/shots/<name>.ready，等宿主机 simctl 截图后写回
// <name>.done 再继续；宿主机没有截图时会跳过等待，不影响断言。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/main.dart' as app;
import 'package:flowledger/ui/pages/bill_export_guide_page.dart';
import 'package:integration_test/integration_test.dart';

Future<void> settle(WidgetTester tester, {int ms = 400}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> waitFor(
  WidgetTester tester,
  Finder finder, {
  int seconds = 45,
}) async {
  final sw = Stopwatch()..start();
  while (sw.elapsed.inSeconds < seconds) {
    if (finder.evaluate().isNotEmpty) {
      await settle(tester, ms: 250);
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
  }
  throw StateError('timeout waiting for $finder');
}

Future<void> shot(WidgetTester tester, String name) async {
  final dir = Directory('${Directory.systemTemp.parent.path}/Documents/shots');
  if (!dir.existsSync()) return;
  final ready = File('${dir.path}/$name.ready');
  final done = File('${dir.path}/$name.done');
  final sw = Stopwatch()..start();
  await tester.runAsync(() async {
    if (done.existsSync()) done.deleteSync();
    ready.writeAsStringSync('1');
    while (!done.existsSync() && sw.elapsed.inSeconds < 15) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  });
  // 截图可能比标记晚一拍，等宿主机写完再继续。
  await settle(tester, ms: 400);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('导入账单页与微信、支付宝导出账单指引', (tester) async {
    await tester.runAsync(() async {
      // 让模拟器上的容器同意隐私政策、把设置加入托盘，直接进账本。
      final home = Directory.systemTemp.parent;
      final support = Directory('${home.path}/Library/Application Support');
      await support.create(recursive: true);
      const accepted = '2026-12-26T03:00:00.000Z';
      await File('${support.path}/ui_prefs.json').writeAsString(
        jsonEncode({
          'accountTrackingEnabled': false,
          'billArchiveRecoveryVersion': 1,
          'privacyConsent': {
            'version': '2026-11-18',
            'acceptedAt': accepted,
            'sensitiveAcceptedAt': accepted,
          },
          'iosOnboardingCompletedAt': accepted,
          'trayPagesV2': [
            'income',
            'allocation',
            'debts',
            'accounts',
            'settings',
          ],
        }),
      );
      await File('${support.path}/privacy_consent.json').writeAsString(
        jsonEncode({
          'granted': true,
          'policyVersion': '2026-11-18',
          'pageRead': true,
          'pageOcr': true,
          'autoOpenCaptureReview': false,
          'captureMissedNotify': false,
          'updatedAt': accepted,
        }),
      );
      final shots = Directory('${home.path}/Documents/shots');
      if (!shots.existsSync()) shots.createSync(recursive: true);
    });
    app.main();
    await waitFor(tester, find.byKey(const ValueKey('tray-tab-settings')));

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')).first);
    await waitFor(tester, find.text('账单导入'));
    await settle(tester, ms: 400);

    await tester.tap(find.text('账单导入'));
    await waitFor(tester, find.byKey(const ValueKey('import-local-bill')));
    await waitFor(tester, find.byKey(const ValueKey('open-wechat-guide')));
    await waitFor(tester, find.byKey(const ValueKey('open-alipay-guide')));
    expect(tester.takeException(), isNull);
    await shot(tester, '01_import_page');

    await tester.tap(find.byKey(const ValueKey('open-wechat-guide')));
    await waitFor(tester, find.text('微信导出账单'));
    await waitFor(
      tester,
      find.text(BillExportGuidePage.wechatSteps.first.title),
    );
    expect(tester.takeException(), isNull);
    await settle(tester, ms: 600);
    await shot(tester, '02_guide_top');

    // 往下滚到第 2、3 步，确认截图与卡片逐条渲染。
    final second = find.text(BillExportGuidePage.wechatSteps[1].title);
    await tester.scrollUntilVisible(
      second,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester, ms: 500);
    expect(second, findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    expect(tester.takeException(), isNull);
    await shot(tester, '03_guide_steps');

    // 滚到最后一步再截一张。
    final last = find.text(BillExportGuidePage.wechatSteps.last.title);
    await tester.scrollUntilVisible(
      last,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester, ms: 500);
    expect(last, findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, '04_guide_last');

    // 返回导入页，再看支付宝指引。
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester, ms: 600);
    await waitFor(tester, find.byKey(const ValueKey('open-alipay-guide')));
    await tester.tap(find.byKey(const ValueKey('open-alipay-guide')));
    await waitFor(tester, find.text('支付宝导出账单'));
    await waitFor(
      tester,
      find.text(BillExportGuidePage.alipaySteps.first.title),
    );
    expect(tester.takeException(), isNull);
    await settle(tester, ms: 600);
    await shot(tester, '05_alipay_guide_top');

    final alipayLast = find.text(BillExportGuidePage.alipaySteps.last.title);
    await tester.scrollUntilVisible(
      alipayLast,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester, ms: 500);
    expect(alipayLast, findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, '06_alipay_guide_last');

    // 回到导入页，滚到导入历史看就地列出的归档记录。
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester, ms: 600);
    await waitFor(tester, find.byKey(const ValueKey('import-history-card')));
    await tester.scrollUntilVisible(
      find.text('导入历史'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester, ms: 400);
    expect(find.text('未处理的账单'), findsNothing);
    expect(find.text('导入历史'), findsOneWidget);
    expect(find.text('导出教程'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, '07_import_history');
  });
}
