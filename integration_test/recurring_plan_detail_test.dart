// ignore_for_file: deprecated_member_use
// 周期计划详情验收驱动：在 iPhone 17 模拟器上跑真实渲染，依次截取
// 模板卡 + 未完成 / 进行中段 → 未开始段（默认只铺一期）→ 点击加载更多 →
// 带截止日期的规则报「共 x 个」。
// 每到取景点写 <Documents>/shots/<name>.ready，宿主机截图后写 <name>.done。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flowledger/ui/pages/recurring_rule_detail_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/planning_test_support.dart';

Future<void> settle(WidgetTester tester, {int rounds = 4, int ms = 350}) async {
  await tester.runAsync(
    () => Future<void>.delayed(Duration(milliseconds: ms)),
  );
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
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

  testWidgets('周期计划详情验收', (tester) async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 16, 12),
    );
    // 工资：每月 16 日，长期；11 月那期逾期未完成，12.16 当天进行中。
    final salary = await createRecurringActivity(
      session: session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 1099200,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 11, 16),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RecurringRuleDetailPage(session: session, ruleId: salary),
      ),
    );
    await settle(tester);
    expect(find.text('结束时间：长期'), findsOneWidget);
    expect(find.text('无进行中计划'), findsNothing);
    await shot(tester, '01-salary-detail');

    // 滚到未开始段：默认只铺最近一期，底部是「点击加载更多」。
    final loadMore = find.byKey(
      const ValueKey('recurring-rule-detail-load-more'),
    );
    await scrollTo(tester, loadMore);
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-upcoming-total')),
      findsNothing,
    );
    await shot(tester, '02-salary-upcoming');

    await tester.tap(loadMore);
    await settle(tester);
    await shot(tester, '03-salary-load-more');

    // 房租：有截止日期，未开始段报「共 3 个」，模板卡写结束日期。
    final rent = await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 11, 16),
      endingOn: DateTime(2027, 3, 16),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RecurringRuleDetailPage(
          key: const ValueKey('rent-detail'),
          session: session,
          ruleId: rent,
        ),
      ),
    );
    await settle(tester);
    expect(find.text('结束时间：2027.03.16'), findsOneWidget);
    expect(find.text('共 3 个'), findsOneWidget);
    await shot(tester, '04-rent-ended');

    // 还没开始、当天也没有期次的规则：未完成 / 进行中两段都写「无」。
    final monthly = await createRecurringActivity(
      session: session,
      title: '话费',
      direction: PlanBudgetDirection.outflow,
      amountCents: 3900,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 20),
      endingOn: DateTime(2027, 3, 20),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RecurringRuleDetailPage(
          key: const ValueKey('monthly-detail'),
          session: session,
          ruleId: monthly,
        ),
      ),
    );
    await settle(tester);
    expect(find.text('无未完成计划'), findsOneWidget);
    expect(find.text('无进行中计划'), findsOneWidget);
    // 默认只铺最近一期：12.20 出来，1.20 要等「点击加载更多」。
    expect(find.text('2026.12.20'), findsOneWidget);
    expect(find.text('2027.01.20'), findsNothing);
    await shot(tester, '05-no-active');
  });
}
