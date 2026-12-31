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

  testWidgets('周期事件归属预算：核销后详情显示上级预算与核销标记', (tester) async {
    final stamp = DateTime.now().millisecondsSinceEpoch % 100000;
    final budgetTitle = '宠物预算$stamp';
    final ruleTitle = '宠物医保$stamp';
    final txnDesc = '医保缴费$stamp';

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

    // 1) 在「分配」页新建一笔单期支出预算。
    await tester.tap(find.byKey(const ValueKey('tray-tab-allocation')).first);
    await waitFor(tester, find.byKey(const ValueKey('allocation-rules-list')));
    await scrollTo(tester, find.byKey(const ValueKey('allocation-add-expense')));
    await tester.tap(find.byKey(const ValueKey('allocation-add-expense')));
    await waitFor(
      tester,
      find.byKey(const ValueKey('expense-plan-create-budget')),
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-create-budget')));
    await waitFor(tester, find.byKey(const ValueKey('expense-plan-title')));
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      budgetTitle,
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '500',
    );
    await settle(tester, ms: 400);
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await settle(tester, ms: 700);
    final leverage = find.byKey(const ValueKey('income-leverage-confirm'));
    if (leverage.evaluate().isNotEmpty) {
      await tester.tap(leverage);
      await settle(tester, ms: 700);
    }
    await waitFor(tester, find.text(budgetTitle));

    // 2) 新建周期支出，并把「归属预算」选成刚才那笔预算。
    await scrollTo(
      tester,
      find.byKey(const ValueKey('allocation-add-recurring')),
    );
    await tester.tap(find.byKey(const ValueKey('allocation-add-recurring')));
    await waitFor(tester, find.byKey(const ValueKey('recurring-event-title')));
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-title')),
      ruleTitle,
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '200',
    );
    await settle(tester, ms: 400);
    await scrollTo(tester, find.byKey(const ValueKey('recurring-event-budget')));
    await tester.tap(find.byKey(const ValueKey('recurring-event-budget')));
    await waitFor(
      tester,
      find.byKey(const ValueKey('recurring-event-budget-none')),
    );
    final budgetOption = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text(budgetTitle),
    );
    await waitFor(tester, budgetOption);
    await tester.tap(budgetOption.first);
    await settle(tester, ms: 500);
    // 编辑页的「归属预算」行显示选中的预算名。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('recurring-event-budget')),
        matching: find.text(budgetTitle),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await settle(tester, ms: 800);
    await waitFor(tester, find.text(ruleTitle));

    // 3) 回首页记一笔支出。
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
      '200',
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '例如 午饭、朋友代付',
      ),
      txnDesc,
    );
    await settle(tester, ms: 400);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-footer')),
        matching: find.text('保存'),
      ),
    );
    await settle(tester, ms: 700);
    await waitFor(tester, find.text(txnDesc));

    // 4) 打开这笔流水的详情 → 核销到周期期次。
    await tester.tap(find.text(txnDesc).first);
    await waitFor(tester, find.byKey(const ValueKey('txn-actions-menu')));
    await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
    await waitFor(tester, find.byKey(const ValueKey('txn-write-off')));
    await tester.tap(find.byKey(const ValueKey('txn-write-off')));
    await waitFor(tester, find.text('核销待还'));
    final option = find.descendant(
      of: find.byKey(const ValueKey('write-off-targets')),
      matching: find.text(ruleTitle),
    );
    await waitFor(tester, option);
    // 点对象：按金额自动匹配它名下的期次条目。
    await tester.tap(option.first);
    await settle(tester, ms: 900);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('write-off-targets')),
        matching: find.textContaining('周期期次'),
      ),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await settle(tester, ms: 900);

    // 5) 核销后：详情出现「已核销」标记；「计划」行显示上级预算而不是期次。
    await waitFor(
      tester,
      find.byKey(const ValueKey('txn-write-off-marks')),
    );
    expect(find.textContaining('$ruleTitle ·'), findsWidgets);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('txn-plan-link')),
        matching: find.textContaining(budgetTitle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('txn-plan-link')),
        matching: find.textContaining(ruleTitle),
      ),
      findsNothing,
    );
    await settle(tester, ms: 1500);
  });
}
