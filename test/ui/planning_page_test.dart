// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/ui/pages/planning_page.dart';
import 'package:flowledger/ui/pages/settings_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('PP-01 未来收支页显示预计流水与添加入口', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '下月房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 5),
    );

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('未来收支'), findsOneWidget);
    expect(find.text('下月房租'), findsOneWidget);
    expect(find.textContaining('5000.00'), findsWidgets);
    expect(find.byKey(const ValueKey('planning-add')), findsOneWidget);
  });

  testWidgets('PP-02 设置账本区显示未来收支入口', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            opCount: 0,
            dataDirectory: '/tmp/ledger',
            device: const UnsupportedDeviceBridge(),
            session: session,
            showAppBar: false,
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-planning')),
      300,
    );
    expect(find.text('未来收支'), findsOneWidget);
  });

  testWidgets('PP-03 到期流水显示匹配候选，点击后建立关联', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSessionWithExpense(520000);
    final flowId = session.planning.flows.single.spec.id;
    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('planning-flow-menu:$flowId')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('关联流水'));
    await tester.pumpAndSettle();
    expect(find.text('房租 · 5200.00'), findsOneWidget);
    await tester.tap(find.text('确认关联'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已结算'), findsWidgets);
    expect(session.view.txns.single.amountCents, 520000);
  });

  testWidgets('PP-04 已过末日的期次进入待确认分组', (tester) async {
    usePhoneHeight(tester);
    final (session, clock) = await planningSession();
    // 今天是 11-22，这笔房租 11-10 到期、末日 11-15 已过且未结清。
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '上月房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 11, 10),
      expectedFrom: DateTime(2026, 11, 10),
      expectedTo: DateTime(2026, 11, 16),
    );
    expect(session.planning.flows.single.state, FutureFlowState.overdue);
    clock.value = DateTime(2026, 11, 22, 12);
    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('待确认'), findsWidgets);
    expect(find.text('上月房租'), findsOneWidget);
    expect(find.textContaining('待确认'), findsWidgets);
  });
}
