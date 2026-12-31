// ignore_for_file: deprecated_member_use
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

  testWidgets('流水详情更多操作可以把支出核销到周期期次', (tester) async {
    await tester.runAsync(() async {
      // 让模拟器上的容器同意隐私政策，直接进入账本。
      final home = Directory.systemTemp.parent;
      final support = Directory('${home.path}/Library/Application Support');
      await support.create(recursive: true);
      const accepted = '2026-12-23T03:00:00.000Z';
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

    // 新建一条月度周期支出规则，供后面核销到它的期次。
    await tester.tap(find.byKey(const ValueKey('tray-tab-allocation')).first);
    await waitFor(tester, find.byKey(const ValueKey('allocation-rules-list')));
    await scrollTo(
      tester,
      find.byKey(const ValueKey('allocation-add-recurring')),
    );
    await tester.tap(find.byKey(const ValueKey('allocation-add-recurring')));
    await waitFor(tester, find.byKey(const ValueKey('recurring-event-title')));
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-title')),
      '核销测试房租',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '3000',
    );
    await settle(tester, ms: 500);
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await settle(tester, ms: 800);
    await waitFor(tester, find.text('核销测试房租'));

    // 回首页记一笔支出：第一次点首页格切回首页，再点一次打开记一笔。
    await tester.tap(find.byKey(const ValueKey('tray-tab-home')).first);
    await waitFor(tester, find.textContaining('本月收支'));
    await tester.tap(find.byKey(const ValueKey('tray-tab-home')).first);
    await waitFor(tester, find.byKey(const ValueKey('add-txn-page')));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-page')),
        matching: find.text('支出'),
      ),
    );
    await settle(tester);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-page')),
        matching: find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == '金额（元）',
        ),
      ),
      '1000',
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '例如 午饭、朋友代付',
      ),
      '核销测试房租',
    );
    await settle(tester, ms: 400);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-footer')),
        matching: find.text('保存'),
      ),
    );
    await settle(tester, ms: 700);
    await waitFor(tester, find.text('核销测试房租'));

    // 打开这条流水的详情 → 右上角更多操作 → 核销。
    await tester.tap(find.text('核销测试房租').first);
    await waitFor(tester, find.byKey(const ValueKey('txn-actions-menu')));
    await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
    await waitFor(tester, find.byKey(const ValueKey('txn-write-off')));
    await tester.tap(find.byKey(const ValueKey('txn-write-off')));
    await waitFor(tester, find.text('核销待还'));

    final option = find.descendant(
      of: find.byKey(const ValueKey('write-off-targets')),
      matching: find.text('核销测试房租'),
    );
    await waitFor(tester, option);
    // 留时间给外部截图核销对象选择弹层。
    await settle(tester, ms: 2500);
    // 点对象：按金额自动匹配它名下的期次条目，条目展开并进入选中态。
    await tester.tap(option.first);
    await settle(tester, ms: 800);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('write-off-targets')),
        matching: find.textContaining('周期期次'),
      ),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await settle(tester, ms: 800);
    await waitFor(tester, find.textContaining('已核销'));
    await settle(tester, ms: 2500);
  });
}
