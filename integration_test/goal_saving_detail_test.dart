// 攒钱明细验收驱动：在 iPhone 17 模拟器上跑真实渲染，依次截取
// 目标详情（含期初留存明细）→ 记一笔留存弹窗 → 保存后的明细与已攒合计。
// 每到取景点写 <Documents>/shots/<name>.ready，宿主机截图后写 <name>.done。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/pages/plan_detail_page.dart';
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('攒钱明细验收', (tester) async {
    final (session, _) = await planningSession();
    final goalId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '换电脑',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2027, 6, 1),
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 100000,
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: PlanDetailPage(session: session, planId: goalId),
      ),
    );
    await settle(tester);
    expect(find.textContaining('期初留存'), findsWidgets);
    await shot(tester, '01-goal-detail');

    await tester.tap(find.byKey(const ValueKey('plan-adjust-saved')));
    await settle(tester);
    await shot(tester, '02-saving-dialog');

    await tester.enterText(
      find.byKey(const ValueKey('plan-saved-amount')),
      '500',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-saved-note')),
      '本月预算结余',
    );
    await tester.tap(find.byKey(const ValueKey('plan-saved-save')));
    await settle(tester);

    expect(session.planSavingLedger.savedCentsOf(goalId), 150000);
    expect(session.planSavingLedger.recordsOf(goalId), hasLength(2));
    expect(find.textContaining('本月预算结余'), findsOneWidget);
    await shot(tester, '03-saving-recorded');
  });
}
