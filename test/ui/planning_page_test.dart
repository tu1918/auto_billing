// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/pages/planning_page.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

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

    expect(find.text('规划'), findsWidgets);
    expect(find.text('下月房租'), findsOneWidget);
    expect(find.textContaining('5000.00'), findsWidgets);
    expect(find.byKey(const ValueKey('planning-add')), findsOneWidget);
  });

  testWidgets('PP-02 未来收支入口在规划页签里', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('plan-open-planning')), findsOneWidget);
  });

  testWidgets('PP-02b 规划预算与收支跟随时间区间更新', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '下月房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 5),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('下月房租'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-nextMonth')));
    await tester.pumpAndSettle();

    expect(find.text('下月房租'), findsOneWidget);
    expect(find.textContaining('5000.00'), findsWidgets);
  });

  testWidgets('PP-02c 自定义日期选择器使用液态玻璃', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final glassMode = ValueNotifier(GlassEffectMode.liquid);
    addTearDown(glassMode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: GlassEffectScope(
          notifier: glassMode,
          child: Scaffold(body: PlanningOverviewPage(session: session)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-custom')));
    await tester.pumpAndSettle();

    expect(find.text('自定义区间'), findsOneWidget);
    expect(find.byType(GlassDatePicker), findsNothing);
    expect(find.byType(GlassSegmentedControl), findsNothing);
    expect(
      find.byKey(const ValueKey('planning-picker-day-16')),
      findsOneWidget,
    );
  });

  testWidgets('PP-02e 同一张月历选择区间，终点为空心', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-picker-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-picker-day-16')));
    await tester.pumpAndSettle();
    expect(find.text('选择结束日'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('planning-picker-day-20')));
    await tester.pumpAndSettle();

    final start = tester.widget<Container>(
      find.byKey(const ValueKey('planning-picker-start')),
    );
    final end = tester.widget<Ink>(
      find.byKey(const ValueKey('planning-picker-end')),
    );
    final startDecoration = start.decoration! as BoxDecoration;
    final endDecoration = end.decoration! as BoxDecoration;
    expect(startDecoration.color, isNotNull);
    expect(startDecoration.border, isNull);
    expect(endDecoration.color, isNull);
    expect(endDecoration.border, isNotNull);

    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('12月16日 – 12月20日'), findsOneWidget);
  });

  testWidgets('PP-02f 区间头随页面滚动连续收起', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<PlanningRangeSelector>(find.byType(PlanningRangeSelector))
          .collapse,
      0,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -96));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PlanningRangeSelector>(find.byType(PlanningRangeSelector))
          .collapse,
      1,
    );
  });

  testWidgets('PP-02d 空区间也显示收支日历', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('这个区间暂无计划收支。'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('收支日历'), findsNothing);
    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-prev')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-next')),
      findsOneWidget,
    );
  });

  testWidgets('PP-03 到期流水显示匹配候选，点击后建立关联', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSessionWithExpense(520000);
    final flowId = session.planning.flows.single.spec.id;
    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(ValueKey('planning-flow:$flowId')));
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
