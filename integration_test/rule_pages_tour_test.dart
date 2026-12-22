// ignore: deprecated_member_use
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/main.dart' as app;
import 'package:integration_test/integration_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

Future<void> settle(WidgetTester tester, {int ms = 400}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> waitFor(WidgetTester tester, Finder finder, {int seconds = 45}) async {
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
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
      .where((text) => text.isNotEmpty)
      .take(40)
      .toList();
  throw StateError('timeout waiting for $finder; texts=$texts');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('计划规则三页与托盘验收', (tester) async {
    await tester.runAsync(() async {
      // 让真机 / 模拟器上的已有容器同意隐私政策，直接进入账本。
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

    // 默认托盘：首页、收入、分配、往来。
    await waitFor(tester, find.byKey(const ValueKey('tray-tab-income')));
    expect(find.byKey(const ValueKey('tray-tab-allocation')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-debts')), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('tray-tab-income')).first);
    await waitFor(tester, find.byKey(const ValueKey('income-rules-list')));

    await tester.tap(find.byKey(const ValueKey('tray-tab-allocation')).first);
    await waitFor(tester, find.byKey(const ValueKey('allocation-rules-list')));

    await tester.tap(find.byKey(const ValueKey('tray-tab-debts')).first);
    await settle(tester, ms: 600);
    expect(find.text('债权对象'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('tray-tab-home')).first);
    await settle(tester);
    expect(find.text('本月收支'), findsOneWidget);

    // 首页之外的展示页都可以从「更多操作」移出托盘。
    Future<void> removeFromTray(String suffix) async {
      await tester.tap(find.byKey(ValueKey('tray-tab-$suffix')).first);
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
      await settle(tester);
      await tester.tap(find.text('移出托盘'));
      await settle(tester, ms: 600);
    }

    await removeFromTray('debts');
    await removeFromTray('allocation');
    await removeFromTray('income');

    // 只剩首页：托盘隐藏，记一笔居中。
    expect(find.byType(GlassTabBar), findsNothing);
    final action = find.byKey(const ValueKey('tray-action'));
    expect(action, findsOneWidget);
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getCenter(action).dx, closeTo(width / 2, 2));

    // 从「我的」重新加回托盘：收入 / 分配 / 往来。
    Future<void> addFromMyPage(String entryKey) async {
      await tester.tap(find.byKey(const ValueKey('page-tool-mine')));
      await waitFor(tester, find.byKey(const ValueKey('my-page')));
      await tester.tap(find.byKey(ValueKey(entryKey)));
      await settle(tester, ms: 500);
      await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
      await settle(tester);
      await tester.tap(find.text('加入托盘'));
      await settle(tester, ms: 500);
      await tester.binding.handlePopRoute();
      await settle(tester, ms: 500);
      await tester.binding.handlePopRoute();
      await settle(tester, ms: 500);
    }

    await addFromMyPage('my-income');
    await addFromMyPage('my-allocation');
    await addFromMyPage('my-debts');
    expect(find.byKey(const ValueKey('tray-tab-income')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-allocation')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-debts')), findsWidgets);
  });
}