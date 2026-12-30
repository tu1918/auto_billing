// 托盘图标激活动画时长验收：在 iPhone 17 模拟器上点击托盘页签，
// 确认动画在 600ms 内完成，中途仍处于「未播完」状态。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/main.dart' as app;
import 'package:flowledger/ui/widgets/tray_tab_icon.dart';
import 'package:integration_test/integration_test.dart';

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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('托盘页签激活动画时长', (tester) async {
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
    await waitFor(tester, find.byKey(const ValueKey('tray-tab-income')));

    double progressOf(String page) => tester
        .widgetList<TrayTabIcon>(find.byType(TrayTabIcon))
        .firstWhere((TrayTabIcon glyph) => glyph.page.name == page)
        .progress
        .value;

    await tester.tap(find.byKey(const ValueKey('tray-tab-income')).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final mid = progressOf('income');
    debugPrint('[tray] 200ms progress = $mid');
    expect(mid, greaterThan(0));
    expect(mid, lessThan(1));

    await tester.pump(const Duration(milliseconds: 500));
    final done = progressOf('income');
    debugPrint('[tray] 700ms progress = $done');
    expect(done, 1);
  });
}
