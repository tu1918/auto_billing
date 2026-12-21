// 著作权登记说明书截图驱动脚本：在 iPhone 17 模拟器上跑真实 App，
// 按主体功能（创建流水 / 账户管理 / 计划与预算 / 报表）依次操作界面，
// 每到取景点写 <Documents>/shots/<name>.ready，等宿主机用 simctl 截图后
// 写回 <name>.done 再继续。宿主机配套脚本：/tmp/shots_watch.sh
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/main.dart' as app;
import 'package:flowledger/ui/pages/expense_plan_editor_page.dart';
import 'package:flowledger/ui/pages/recurring_event_editor_page.dart';
import 'package:flowledger/ui/pages/report_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

Future<void> settle(WidgetTester tester, {int rounds = 4, int ms = 350}) async {
  // 先等真实时间（异步 IO / 派生计算），再补帧渲染动画结果。
  await tester.runAsync(
    () => Future<void>.delayed(Duration(milliseconds: ms)),
  );
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> waitFor(WidgetTester tester, Finder finder, {int seconds = 45}) async {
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

Future<void> dismissSnacks(WidgetTester tester, {int seconds = 8}) async {
  final sw = Stopwatch()..start();
  while (sw.elapsed.inSeconds < seconds &&
      find.byType(SnackBar).evaluate().isNotEmpty) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
  }
}

Future<void> shot(WidgetTester tester, String name) async {
  await dismissSnacks(tester);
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

Finder hintText(String hint) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == hint,
);

Finder labelText(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('著作权说明书主体功能截图', (tester) async {
    const dlg = const ValueKey('add-txn-page');
    // 全新容器：先写入隐私同意与偏好（含账户追踪开关），跳过同意页/引导页。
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

    // ---------------------------------------------------- 创建流水
    await tester.tap(find.byKey(const ValueKey('tray-action')));
    await settle(tester);
    await tester.enterText(
      find.descendant(of: find.byKey(dlg), matching: labelText('金额（元）')),
      '128.60',
    );
    await tester.enterText(hintText('例如 午饭、朋友代付'), '超市采购');
    await tester.enterText(
      find.descendant(
        of: find.byKey(dlg),
        matching: labelText('账户'),
      ),
      '微信零钱',
    );
    await shot(tester, '06_add_txn_dialog');
    await dismissSnacks(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('add-txn-footer')),
        matching: find.text('保存'),
      ),
    );
    await settle(tester);

    Future<void> pickAccount(Finder scope, String name) async {
      await tester.tap(
        find.descendant(of: scope, matching: find.byKey(const ValueKey('add-txn-account-picker'))),
      );
      await settle(tester);
      if (find.text(name).evaluate().isEmpty) {
        final texts = <String>[
          for (final w in tester.allWidgets)
            if (w is Text && (w.data?.isNotEmpty ?? false)) w.data!,
        ];
        throw StateError('account option not visible: $name | texts=${texts.join('/')}');
      }
      await tester.tap(find.text(name).last);
      await settle(tester);
    }

    Future<void> addTxn({
      required String group,
      required String amount,
      required String desc,
      required String account,
      bool manualAccount = false,
    }) async {
      await tester.tap(find.byKey(const ValueKey('tray-action')));
      await settle(tester);
      await tester.tap(
        find.descendant(of: find.byKey(dlg), matching: find.text(group)),
      );
      await settle(tester);
      await tester.enterText(
        find.descendant(of: find.byKey(dlg), matching: labelText('金额（元）')),
        amount,
      );
      await tester.enterText(hintText('例如 午饭、朋友代付'), desc);
      if (manualAccount) {
        await tester.tap(
          find.descendant(
            of: find.byKey(dlg),
            matching: find.byKey(const ValueKey('add-txn-account-picker')),
          ),
        );
        await settle(tester);
        await tester.tap(find.text('其他（手动输入）').last);
        await settle(tester);
        await tester.enterText(
          find.descendant(of: find.byKey(dlg), matching: labelText('账户名称')),
          account,
        );
      } else {
        await pickAccount(find.byKey(dlg), account);
      }
      await dismissSnacks(tester);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('add-txn-footer')),
          matching: find.text('保存'),
        ),
      );
      await settle(tester);
      if (find.byKey(const ValueKey('tray-action')).evaluate().isEmpty) {
        final texts = <String>[
          for (final w in tester.allWidgets)
            if (w is Text && (w.data?.isNotEmpty ?? false)) w.data!,
        ];
        throw StateError('dialog still open after save ($desc): ${texts.join('/')}');
      }
    }

    await addTxn(group: '收入', amount: '18500', desc: '12月工资', account: '招商银行储蓄卡', manualAccount: true);
    await addTxn(group: '支出', amount: '32.00', desc: '咖啡', account: '零钱');
    await addTxn(group: '支出', amount: '6.00', desc: '地铁通勤', account: '零钱');
    await addTxn(group: '支出', amount: '89.90', desc: '图书采购', account: '零钱');

    await shot(tester, '01_home_overview');

    // ---------------------------------------------------- 账户管理
    await tester.tap(find.text('账户').last);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('tray-action')));
    await settle(tester);
    await shot(tester, '03_add_account_dialog');
    await tester.tap(find.text('取消'));
    await settle(tester);

    Future<void> claim(String name, String balance) async {
      await tester.tap(find.text(name));
      await settle(tester);
      await tester.tap(find.text('注册并登记余额'));
      await settle(tester);
      await tester.enterText(labelText('当前余额（元）'), balance);
      if (name == '招商银行储蓄卡') {
        await shot(tester, '05_balance_dialog');
      }
      await tester.tap(find.text('注册'));
      await settle(tester);
      await tester.tap(find.byTooltip('返回'));
      await settle(tester);
    }

    await claim('招商银行储蓄卡', '12860.00');
    await claim('零钱', '2350.50');
    await shot(tester, '02_accounts_list');
    await tester.tap(find.text('招商银行储蓄卡'));
    await settle(tester);
    await shot(tester, '04_account_detail');
    await tester.tap(find.byTooltip('返回'));
    await settle(tester);

    // ---------------------------------------------------- 流水列表与详情
    await tester.tap(find.text('流水').last);
    await settle(tester);
    await shot(tester, '07_txns_list');
    await tester.tap(find.text('超市采购'));
    await settle(tester);
    await shot(tester, '08_txn_detail');
    await tester.tap(find.byTooltip('关闭'));
    await settle(tester);

    // ---------------------------------------------------- 报表（汇总形态）
    await tester.tap(find.byIcon(Icons.bar_chart_outlined).first);
    await settle(tester);
    await shot(tester, '14_report_summary');
    await tester.drag(find.byType(ReportPage), const Offset(0, -750));
    await settle(tester);
    await shot(tester, '15_report_categories');
    await tester.tap(find.byIcon(Icons.receipt_long_outlined).first);
    await settle(tester);

    // ---------------------------------------------------- 计划与预算
    // ---------------------------------------------------- 计划与预算
    await tester.tap(find.text('规划').last);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('tray-action')));
    await settle(tester);
    await shot(tester, '10_plan_create_sheet');
    await tester.tap(find.text('支出计划'));
    await settle(tester);
    final budgetPage = find.byType(ExpensePlanEditorPage);
    await tester.enterText(
      find.descendant(of: budgetPage, matching: labelText('预算名称')),
      '12月日常预算',
    );
    await tester.enterText(
      find.descendant(of: budgetPage, matching: labelText('预算总额')),
      '6000',
    );
    await shot(tester, '13_budget_editor');
    await tester.tap(
      find.descendant(of: budgetPage, matching: find.text('保存')),
    );
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('tray-action')));
    await settle(tester);
    await tester.tap(find.text('周期事件'));
    await settle(tester);
    final recurPage = find.byType(RecurringEventEditorPage);
    await tester.enterText(
      find.descendant(of: recurPage, matching: hintText('例如工资、房租、会员订阅')),
      '房租',
    );
    await tester.enterText(
      find.descendant(of: recurPage, matching: labelText('每次金额')),
      '3500',
    );
    await shot(tester, '11_plan_editor');
    await tester.tap(
      find.descendant(of: recurPage, matching: find.text('保存')),
    );
    await settle(tester);

    await tester.tap(find.text('规划').last);
    await settle(tester);
    await shot(tester, '09_planning_overview');
    await tester.ensureVisible(find.text('房租').first);
    await settle(tester, ms: 200);
    await tester.tap(find.text('房租').first);
    await settle(tester);
    await waitFor(tester, find.byTooltip('返回'), seconds: 15);
    await shot(tester, '12_plan_detail');
    if (find.byTooltip('返回').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('返回'));
      await settle(tester);
    }

    await tester.runAsync(() async {
      final dir = Directory(
        '${(await getApplicationDocumentsDirectory()).path}/shots',
      );
      await File('${dir.path}/ALL.done').writeAsString('ok');
    });
  }, timeout: const Timeout(Duration(minutes: 30)));
}
