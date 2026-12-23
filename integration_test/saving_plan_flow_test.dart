// ignore: deprecated_member_use
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/main.dart' as app;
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
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
      .where((text) => text.isNotEmpty)
      .take(40)
      .toList();
  throw StateError('timeout waiting for $finder; texts=$texts');
}

Future<void> scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await settle(tester, ms: 250);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('攒钱计划：两级弹层新建、目标攒算月额、攒一笔占用预算', (tester) async {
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
    await waitFor(tester, find.byKey(const ValueKey('tray-tab-allocation')));
    await tester.tap(find.byKey(const ValueKey('tray-tab-allocation')).first);
    await waitFor(tester, find.byKey(const ValueKey('allocation-rules-list')));

    // 先建一个支出预算，后面攒钱金额从这个预算里占用。
    await scrollTo(
      tester,
      find.byKey(const ValueKey('allocation-add-expense')),
    );
    await tester.tap(find.byKey(const ValueKey('allocation-add-expense')));
    await settle(tester, ms: 600);
    await tester.tap(find.byKey(const ValueKey('expense-plan-create-budget')));
    await waitFor(tester, find.byKey(const ValueKey('expense-plan-title')));
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '生活费',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '5000',
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await settle(tester, ms: 600);
    final leverageConfirm = find.byKey(
      const ValueKey('income-leverage-confirm'),
    );
    if (leverageConfirm.evaluate().isNotEmpty) {
      await tester.tap(leverageConfirm);
      await settle(tester, ms: 600);
    }
    await waitFor(tester, find.text('生活费'));

    // 新建攒钱计划 → 固定攒 → 目标攒。
    await scrollTo(
      tester,
      find.byKey(const ValueKey('allocation-add-saving')),
    );
    await tester.tap(find.byKey(const ValueKey('allocation-add-saving')));
    await waitFor(
      tester,
      find.byKey(const ValueKey('saving-plan-create-fixed')),
    );
    await settle(tester, ms: 500);
    await tester.tap(find.byKey(const ValueKey('saving-plan-create-fixed')));
    await waitFor(
      tester,
      find.byKey(const ValueKey('saving-plan-create-goal')),
    );
    await settle(tester, ms: 500);
    await tester.tap(find.byKey(const ValueKey('saving-plan-create-goal')));
    await waitFor(tester, find.byKey(const ValueKey('plan-editor-page')));

    // 时间范围是一个日历选完整时间段。
    expect(find.byKey(const ValueKey('plan-editor-range')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-editor-start')), findsNothing);
    expect(find.byKey(const ValueKey('plan-editor-end')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '旅行基金',
    );
    await scrollTo(tester, find.byKey(const ValueKey('plan-editor-target')));
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-target')),
      '1800',
    );
    await scrollTo(
      tester,
      find.byKey(const ValueKey('plan-editor-initial-saved')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-initial-saved')),
      '300',
    );
    await settle(tester, ms: 500);
    expect(
      find.byKey(const ValueKey('plan-editor-monthly-computed')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('plan-editor-periodic')), findsNothing);
    // 留时间给外部截图。
    await settle(tester, ms: 2500);

    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await settle(tester, ms: 800);
    await waitFor(tester, find.text('旅行基金'));

    // 打开攒钱计划 → 攒一笔：从生活费预算里调 120 元进来。
    await scrollTo(tester, find.text('旅行基金'));
    await tester.tap(find.text('旅行基金').first);
    await waitFor(tester, find.byKey(const ValueKey('plan-editor-page')));
    await settle(tester, ms: 2500);
    // 攒一笔在页面顶部卡片里，直接可点。
    await tester.tap(find.byKey(const ValueKey('plan-save-one')));
    await settle(tester, ms: 600);
    await tester.enterText(
      find.byKey(const ValueKey('saving-deposit-amount')),
      '120',
    );
    await settle(tester, ms: 2500);
    await tester.tap(find.byKey(const ValueKey('saving-deposit-save')));
    await settle(tester, ms: 800);
    expect(find.textContaining('已攒 ¥ 420'), findsWidgets);
    await settle(tester, ms: 2500);
  });
}