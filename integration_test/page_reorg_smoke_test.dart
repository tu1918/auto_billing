// 页面重构验收驱动：在 iPhone 17 模拟器上跑真实 App，依次打开
// 首页更多操作 → 左上角「我的」→ 五个管理页 → 加入托盘 → 搜索 / 报表，
// 每到取景点写 <Documents>/shots/<name>.ready，宿主机用 simctl 截图。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/main.dart' as app;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

Future<void> settle(WidgetTester tester, {int rounds = 4, int ms = 350}) async {
  await tester.runAsync(
    () => Future<void>.delayed(Duration(milliseconds: ms)),
  );
  for (var i = 0; i < rounds; i++) {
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
      await settle(tester, ms: 200);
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
  await settle(tester, rounds: 6);
  await tester.runAsync(() async {
    final dir = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/shots',
    );
    await dir.create(recursive: true);
    final ready = File('${dir.path}/$name.ready');
    final done = File('${dir.path}/$name.done');
    if (await done.exists()) await done.delete();
    if (await ready.exists()) await ready.delete();
    await ready.writeAsString('go');
    final sw = Stopwatch()..start();
    while (!await done.exists() && sw.elapsed.inSeconds < 120) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!await done.exists()) {
      throw StateError('host did not capture screenshot: $name');
    }
    stdout.writeln('[shot] captured $name');
  });
}

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('页面重构验收', (tester) async {
    await tester.runAsync(() async {
      final home = Directory.systemTemp.parent;
      final support = Directory('${home.path}/Library/Application Support');
      await support.create(recursive: true);
      const accepted = '2026-12-21T03:00:00.000Z';
      await File('${support.path}/ui_prefs.json').writeAsString(
        jsonEncode({
          'accountTrackingEnabled': true,
          'billArchiveRecoveryVersion': 1,
          'privacyConsent': {
            'version': '2026-11-18',
            'acceptedAt': accepted,
            'sensitiveAcceptedAt': accepted,
          },
          'iosOnboardingCompletedAt': accepted,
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
    });
    app.main();
    await waitFor(tester, find.byKey(const ValueKey('tray-action')));
    await shot(tester, 'preog01_home');

    // 首页「更多操作」只列本页动作
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await settle(tester);
    await shot(tester, 'preog02_more_menu');
    await tester.tapAt(const Offset(8, 8));
    await settle(tester);
    // 左上角「我的」
    await tester.tap(find.byKey(const ValueKey('page-tool-mine')));
    await waitFor(tester, find.byKey(const ValueKey('my-page')));
    await shot(tester, 'preog03_my_page');

    // 计划管理
    await tester.tap(find.byKey(const ValueKey('my-plans')));
    await settle(tester);
    await shot(tester, 'preog04_plans_income');
    await tester.tap(find.widgetWithText(Tab, '支出计划'));
    await settle(tester);
    await shot(tester, 'preog05_plans_expense');

    // 右上角更多操作 → 加入托盘
    await tester.tap(find.byTooltip('更多操作'));
    await settle(tester);
    await shot(tester, 'preog06_plans_more');
    await tester.tap(find.text('加入托盘'));
    await settle(tester);
    await back(tester);

    // 债务往来
    await tester.tap(find.byKey(const ValueKey('my-debts')));
    await settle(tester);
    await shot(tester, 'preog07_debts_receivable');
    await tester.tap(find.widgetWithText(Tab, '债务对象'));
    await settle(tester);
    await shot(tester, 'preog08_debts_payable');
    await tester.tap(find.widgetWithText(Tab, '无债'));
    await settle(tester);
    await shot(tester, 'preog09_debts_settled');
    await back(tester);

    // 周期管理
    await tester.tap(find.byKey(const ValueKey('my-recurring')));
    await settle(tester);
    await shot(tester, 'preog10_recurring');
    await back(tester);

    // 账户管理
    await tester.tap(find.byKey(const ValueKey('my-accounts')));
    await settle(tester);
    await shot(tester, 'preog11_accounts');
    await back(tester);

    // 设置
    await tester.tap(find.byKey(const ValueKey('my-settings')));
    await settle(tester);
    await shot(tester, 'preog12_settings');
    await back(tester);
    await back(tester);

    // 回到首页：托盘里多了「计划」这一页
    await settle(tester);
    await shot(tester, 'preog13_home_pinned_tray');

    // 搜索页
    await tester.tap(find.byKey(const ValueKey('page-tool-txnSearch')));
    await settle(tester);
    await shot(tester, 'preog14_search');
    await back(tester);

    // 报表页
    await tester.tap(find.byKey(const ValueKey('page-tool-report')));
    await settle(tester);
    await shot(tester, 'preog15_report');
    await back(tester);

    // 托盘里的计划管理页签
    await tester.tap(find.byKey(const ValueKey('tray-tab-plans')).first);
    await settle(tester);
    await shot(tester, 'preog16_plans_tab');
  });
}
