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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('支出标记待收后仍能标记待还（智能还款计划）', (tester) async {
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
    await waitFor(tester, find.byKey(const ValueKey('tray-tab-home')));

    // 每次跑用独立名字，模拟器里留着上一轮的数据也能复跑。
    final tag = DateTime.now().millisecondsSinceEpoch % 100000;
    final planTitle = '花呗$tag';
    final description = '垫付测试$tag';

    // 先建一个智能还款计划（花呗），待还才有可选的计划。
    await tester.tap(find.byKey(const ValueKey('tray-tab-debts')).first);
    await waitFor(tester, find.byKey(const ValueKey('page-tool-trigger')));
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await waitFor(tester, find.byKey(const ValueKey('debts-smart-repayment')));
    await tester.tap(find.byKey(const ValueKey('debts-smart-repayment')));
    await waitFor(tester, find.byKey(const ValueKey('smart-repayment-add')));
    await tester.tap(find.byKey(const ValueKey('smart-repayment-add')));
    await waitFor(tester, find.byKey(const ValueKey('smart-repayment-title')));
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-title')),
      planTitle,
    );
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-statement-day')),
      '5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-due-day')),
      '25',
    );
    await settle(tester, ms: 400);
    await tester.tap(find.text('保存').last);
    await waitFor(tester, find.text(planTitle));
    await settle(tester, ms: 600);
    await tester.tap(find.byTooltip('返回').first);
    await settle(tester, ms: 600);

    // 回首页记一笔支出。
    await tester.tap(find.byKey(const ValueKey('tray-tab-home')).first);
    await waitFor(tester, find.byKey(const ValueKey('tray-tab-home')));
    await settle(tester, ms: 400);
    await tester.tap(find.byKey(const ValueKey('tray-tab-home')).first);
    await waitFor(tester, find.byKey(const ValueKey('add-txn-page')));
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-page')),
        matching: find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == '金额（元）',
        ),
      ),
      '88',
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '例如 午饭、朋友代付',
      ),
      description,
    );
    await settle(tester, ms: 400);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-footer')),
        matching: find.text('保存'),
      ),
    );
    await settle(tester, ms: 700);
    await waitFor(tester, find.text(description));

    // 流水详情 → 更多操作 → 待收。
    await tester.tap(find.text(description).first);
    await waitFor(tester, find.byKey(const ValueKey('txn-actions-menu')));
    await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
    await waitFor(tester, find.byKey(const ValueKey('txn-mark-receivable')));
    await tester.tap(find.byKey(const ValueKey('txn-mark-receivable')));
    await waitFor(tester, find.text('搜索或新建往来对象'));
    await tester.enterText(find.byType(TextField).last, '同事');
    await settle(tester, ms: 400);
    await tester.tap(find.byKey(const ValueKey('party-create')));
    await waitFor(tester, find.text('标记为可报销垫付'));
    await tester.tap(find.text('标记').last);
    await waitFor(tester, find.textContaining('已标记为可报销垫付'));
    await settle(tester, ms: 600);

    // 再打开同一条流水：待收已经在，待还（智能还款计划）仍然可选。
    await tester.tap(find.text(description).first);
    await waitFor(tester, find.byKey(const ValueKey('txn-actions-menu')));
    await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
    await waitFor(tester, find.byKey(const ValueKey('txn-mark-payable')));
    expect(find.byKey(const ValueKey('txn-mark-receivable')), findsOneWidget);
    expect(find.text('待收'), findsOneWidget);
    expect(find.text('待还'), findsOneWidget);
    await settle(tester, ms: 2500);
    await tester.tap(find.byKey(const ValueKey('txn-mark-payable')));
    await waitFor(tester, find.text('加入哪个智能还款计划？'));
    await waitFor(tester, find.text(planTitle));
    await settle(tester, ms: 2500);
    await tester.tap(find.text(planTitle).last);
    await waitFor(tester, find.textContaining('已加入$planTitle还款计划'));
    await settle(tester, ms: 600);

    // 详情里待收（待收回）与待还（还款计划）同时成立。
    await tester.tap(find.text(description).first);
    await waitFor(tester, find.byKey(const ValueKey('txn-actions-menu')));
    expect(find.text('待收回'), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-repayment-plan')), findsOneWidget);
    expect(find.textContaining('$planTitle还款计划'), findsWidgets);
    await settle(tester, ms: 2500);
  });
}
