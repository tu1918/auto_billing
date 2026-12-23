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

/// 期次卡片本身（不含它里面的时间文本）。
bool _isOccurrenceCard(Widget widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      key.value.startsWith('recurring-rule-detail-occurrence-') &&
      !key.value.startsWith('recurring-rule-detail-occurrence-time-');
}

bool _isOccurrenceTime(Widget widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      key.value.startsWith('recurring-rule-detail-occurrence-time-');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('周期规则详情把具体期次列成卡片：未开始写开始时间、进行中写结束时间', (tester) async {
    await tester.runAsync(() async {
      // 让模拟器上的容器同意隐私政策，直接进入账本。
      final home = Directory.systemTemp.parent;
      final support = Directory('${home.path}/Library/Application Support');
      await support.create(recursive: true);
      const accepted = '2026-12-23T03:00:00.000Z';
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

    // 新建一条月度周期支出规则：首期从现在这一期开始，后面的期次还没开始。
    await scrollTo(
      tester,
      find.byKey(const ValueKey('allocation-add-recurring')),
    );
    await tester.tap(find.byKey(const ValueKey('allocation-add-recurring')));
    await waitFor(tester, find.byKey(const ValueKey('recurring-event-title')));
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-title')),
      '房租',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '3000',
    );
    await settle(tester, ms: 500);
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await settle(tester, ms: 800);
    await waitFor(tester, find.text('房租'));

    // 点规则行进详情：具体期次按卡片列出来。
    await scrollTo(tester, find.text('房租'));
    await tester.tap(find.text('房租').first);
    await waitFor(
      tester,
      find.byKey(const ValueKey('recurring-rule-detail-page')),
    );
    await settle(tester, ms: 600);

    // 只列 2 张卡片：进行中的这一期 + 最近一期未开始；更远的期次不铺出来。
    expect(find.byWidgetPredicate(_isOccurrenceCard), findsNWidgets(2));
    final times = tester
        .widgetList<Text>(find.byWidgetPredicate(_isOccurrenceTime))
        .map((text) => text.data ?? '')
        .toList();
    expect(times.where((text) => text.startsWith('结束 ')), hasLength(1));
    expect(times.where((text) => text.startsWith('开始 ')), hasLength(1));
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-occurrences-count')),
      findsNothing,
    );
    // 留一点时间给外部截图。
    await settle(tester, ms: 2500);
  });
}
