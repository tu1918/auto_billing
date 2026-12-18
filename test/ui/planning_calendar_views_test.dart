import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/planning/planning_ledger.dart';
import 'package:flowledger/ui/widgets/planning_cashflow_calendar.dart';

import '../support/planning_test_support.dart';

PlanningLedger _ledger(LedgerSession session) => buildPlanningLedger(
  session: session,
  period: ReportPeriod.covering(DateTime(2026, 12), ReportPeriodUnit.month),
);

Future<void> _pumpCalendar(WidgetTester tester, LedgerSession session) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PlanningCashflowCalendar(
            ledger: _ledger(session),
            month: DateTime(2026, 12),
            today: session.now,
            onEntryTap: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 每个视图在图里的标记：用来确认当前已经是目标视图。
Key _viewMarker(PlanningCalendarView view) => switch (view) {
  PlanningCalendarView.list => const ValueKey('planning-calendar-list'),
  PlanningCalendarView.multiDay => const ValueKey('planning-calendar-card'),
  PlanningCalendarView.calendar => const ValueKey('planning-calendar-month'),
};

/// 视图切换收成一颗按钮：点一下就切到下一个视图。
Future<void> _switchView(WidgetTester tester, PlanningCalendarView view) async {
  for (var i = 0; i < PlanningCalendarView.values.length; i++) {
    if (find.byKey(_viewMarker(view)).evaluate().isNotEmpty) return;
    await tester.tap(
      find.byKey(const ValueKey('planning-calendar-view-switch')),
    );
    await tester.pumpAndSettle();
  }
  expect(find.byKey(_viewMarker(view)), findsOneWidget);
}

/// 色带的底色；同一个计划在三种视图里应当是同一个颜色。
Color _bandColor(WidgetTester tester, Finder bar) =>
    (tester
                .widget<Ink>(
                  find.descendant(of: bar, matching: find.byType(Ink)),
                )
                .decoration!
            as BoxDecoration)
        .color!;

void main() {
  testWidgets('PCV-01 多日视图按天展示：每天一列并给出当天汇总', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '聚餐',
    );
    await _pumpCalendar(tester, session);

    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('planning-calendar-list')), findsNothing);
    expect(find.byKey(const ValueKey('planning-calendar-month')), findsNothing);
    expect(
      find.byKey(const ValueKey('planning-day:2026-12-05')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-dates')),
      findsOneWidget,
    );
  });

  testWidgets('PCV-02 切到列表：日期在左、收支在右，计划排在日期下面', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 9, 19),
      description: '聚餐',
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行支出',
      amountCents: 120000,
      expectedFrom: DateTime(2026, 12, 8),
      expectedTo: DateTime(2026, 12, 11),
    );
    await _pumpCalendar(tester, session);

    await _switchView(tester, PlanningCalendarView.list);

    expect(
      find.byKey(const ValueKey('planning-calendar-list')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('planning-calendar-card')), findsNothing);
    expect(find.byKey(const ValueKey('planning-calendar-month')), findsNothing);
    // 视图切换不再有「收起日期」：日期一直都在。
    expect(
      find.byKey(const ValueKey('planning-calendar-collapse')),
      findsNothing,
    );

    // 只列有计划的日期；只有收支没有计划的日子不占行。
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-05')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-08')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-09')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-10')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-07')),
      findsNothing,
    );

    // 计划排在日期下面：跨天的计划在它覆盖的每一天里各出现一次。
    for (final day in const ['2026-12-08', '2026-12-09', '2026-12-10']) {
      final group = find.byKey(ValueKey('planning-calendar-day:$day'));
      final title = find.descendant(of: group, matching: find.text('旅行支出'));
      final date = find.descendant(
        of: group,
        matching: find.byKey(ValueKey('planning-calendar-day-head:$day')),
      );
      expect(title, findsOneWidget);
      expect(
        tester.getTopLeft(title).dy,
        greaterThan(tester.getBottomLeft(date).dy),
      );
    }

    // 收支在日期右边。
    final head = find.byKey(
      const ValueKey('planning-calendar-day-head:2026-12-09'),
    );
    final dateText = find.descendant(
      of: head,
      matching: find.text('12月9日 – 周三'),
    );
    final amount = find.descendant(of: head, matching: find.text('¥560'));
    expect(dateText, findsOneWidget);
    expect(amount, findsOneWidget);
    expect(
      tester.getTopLeft(amount).dx,
      greaterThan(tester.getTopLeft(dateText).dx),
    );
  });

  testWidgets('PCV-03 切到日历：日期下面只放净收支，计划是同一条色带', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '聚餐',
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 300000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 6, 10),
      description: '工资',
    );
    final flowId = await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '圣诞礼物',
      amountCents: 60000,
      expectedFrom: DateTime(2026, 12, 18),
      expectedTo: DateTime(2026, 12, 24),
    );
    await _pumpCalendar(tester, session);
    final multiDayColor = _bandColor(
      tester,
      find.byKey(ValueKey('planning-bar:flow:$flowId')),
    );

    await _switchView(tester, PlanningCalendarView.calendar);

    expect(
      find.byKey(const ValueKey('planning-calendar-month')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('planning-calendar-card')), findsNothing);
    expect(find.byKey(const ValueKey('planning-calendar-list')), findsNothing);

    // 日期下面那一格只放净收支：不再分收 / 支两行。
    final expenseCell = find.byKey(
      const ValueKey('planning-calendar-cell:2026-12-05'),
    );
    expect(
      find.descendant(of: expenseCell, matching: find.text('5')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: expenseCell, matching: find.text('−¥560')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: expenseCell, matching: find.text('收')),
      findsNothing,
    );
    expect(
      find.descendant(of: expenseCell, matching: find.text('支')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('planning-calendar-cell:2026-12-06')),
        matching: find.text('+¥3,000'),
      ),
      findsOneWidget,
    );
    // 没有金额的日子只留一个点。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('planning-calendar-cell:2026-12-07')),
        matching: find.text('·'),
      ),
      findsOneWidget,
    );

    // 计划色带：12.18–12.23 跨两周，两段颜色一致；
    // 同一周里跨天只画一条，每段都盖住三格。
    final bars = find.byKey(ValueKey('planning-bar:flow:$flowId'));
    expect(bars, findsNWidgets(2));
    expect(_bandColor(tester, bars.at(0)), multiDayColor);
    expect(_bandColor(tester, bars.at(1)), multiDayColor);
    final cellWidth = tester
        .getSize(
          find.byKey(const ValueKey('planning-calendar-cell:2026-12-18')),
        )
        .width;
    expect(tester.getSize(bars.at(0)).width, greaterThan(cellWidth * 2));
    expect(tester.getSize(bars.at(1)).width, greaterThan(cellWidth * 2));
    // 两段首尾相接：前一段顶到这一周的右边缘，后一段从下一周的左边缘起。
    expect(
      tester.getBottomRight(bars.at(0)).dx,
      closeTo(
        tester
            .getBottomRight(
              find.byKey(const ValueKey('planning-calendar-cell:2026-12-20')),
            )
            .dx,
        0.5,
      ),
    );
    expect(
      tester.getTopLeft(bars.at(1)).dx,
      closeTo(
        tester
            .getTopLeft(
              find.byKey(const ValueKey('planning-calendar-cell:2026-12-21')),
            )
            .dx,
        0.5,
      ),
    );
    // 色带在日期下面。
    final bandTop = tester.getTopLeft(bars.at(0)).dy;
    final cellBottom = tester
        .getBottomLeft(
          find.byKey(const ValueKey('planning-calendar-cell:2026-12-18')),
        )
        .dy;
    expect(bandTop, greaterThanOrEqualTo(cellBottom));
  });

  testWidgets('PCV-04 多日视图一直带日期，不再提供收起日期', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '聚餐',
    );
    await _pumpCalendar(tester, session);

    expect(
      find.byKey(const ValueKey('planning-calendar-dates')),
      findsOneWidget,
    );
    // 收起日期的按钮整个删掉了。
    expect(
      find.byKey(const ValueKey('planning-calendar-collapse')),
      findsNothing,
    );
    // 金额汇总与色带照常。
    expect(
      find.byKey(const ValueKey('planning-day:2026-12-05')),
      findsOneWidget,
    );
    expect(find.textContaining('560'), findsOneWidget);
  });

  testWidgets('PCV-05 日历格子里日期与净收支一直都在', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '聚餐',
    );
    await _pumpCalendar(tester, session);
    await _switchView(tester, PlanningCalendarView.calendar);

    final cell = find.byKey(
      const ValueKey('planning-calendar-cell:2026-12-05'),
    );
    expect(find.descendant(of: cell, matching: find.text('5')), findsOneWidget);
    expect(
      find.descendant(of: cell, matching: find.text('−¥560')),
      findsOneWidget,
    );
    // 收起日期的按钮整个删掉了。
    expect(
      find.byKey(const ValueKey('planning-calendar-collapse')),
      findsNothing,
    );
  });

  testWidgets('PCV-07 窄屏下三种视图都不溢出', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 320000,
      anchorDate: DateTime(2026, 12, 1),
      dailyPaceCents: 10000,
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '圣诞礼物',
      amountCents: 60000,
      expectedFrom: DateTime(2026, 12, 18),
      expectedTo: DateTime(2026, 12, 24),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '聚餐',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    // 默认区间是本周；先切回本月，整月的计划才都在区间里。
    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-month')));
    await tester.pumpAndSettle();

    await _switchView(tester, PlanningCalendarView.list);
    expect(
      find.byKey(const ValueKey('planning-calendar-list')),
      findsOneWidget,
    );

    await _switchView(tester, PlanningCalendarView.calendar);
    // 日历也摆得下；没有任何 RenderFlex 溢出。
    expect(
      find.byKey(const ValueKey('planning-calendar-month')),
      findsOneWidget,
    );
  });

  testWidgets('PCV-09 320 宽的窄屏与超大金额下三种视图都不溢出', (tester) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 123456789,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '大额支出',
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 987654321,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 6, 10),
      description: '大额收入',
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '一个名字特别长的跨月旅行计划',
      amountCents: 60000,
      expectedFrom: DateTime(2026, 12, 18),
      expectedTo: DateTime(2026, 12, 25),
    );
    final ledger = _ledger(session);

    for (final view in PlanningCalendarView.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: PlanningCashflowCalendar(
                key: ValueKey('narrow-${view.name}'),
                ledger: ledger,
                month: DateTime(2026, 12),
                today: session.now,
                onEntryTap: (_) {},
                initialView: view,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }
  });

  testWidgets('PCV-08 列表里预算只列一次，不占任何一天', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 320000,
      anchorDate: DateTime(2026, 12, 1),
      dailyPaceCents: 10000,
    );
    await _pumpCalendar(tester, session);

    await _switchView(tester, PlanningCalendarView.list);

    expect(
      find.byKey(const ValueKey('planning-calendar-list-budgets')),
      findsOneWidget,
    );
    // 预算覆盖整个月，但没有到期日：任何一天都不因为它占一行。
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-01')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-31')),
      findsNothing,
    );
    expect(find.text('支出总预算'), findsOneWidget);
  });

  testWidgets('PCV-11 区间跨月时图的上沿可以翻月', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行支出',
      amountCents: 120000,
      expectedFrom: DateTime(2026, 12, 18),
      expectedTo: DateTime(2026, 12, 24),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlanningCashflowCalendar(
              ledger: buildPlanningLedger(
                session: session,
                // 跨月区间：2026年11月到2027年2月。
                period: ReportPeriod(
                  unit: ReportPeriodUnit.day,
                  start: DateTime(2026, 11),
                  end: DateTime(2027, 2),
                ),
              ),
              month: DateTime(2026, 12),
              today: session.now,
              onEntryTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 标题行不再摆月份；翻月控件在图的上沿。
    expect(find.text('2026年12月'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('planning-calendar-prev')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('planning-calendar-next')));
    await tester.pumpAndSettle();
    expect(find.text('2027年1月'), findsOneWidget);
  });

  testWidgets('PCV-10 视图切换是一颗循环按钮：点一下换一个视图', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    // 列表视图只列有计划的日子，先放一条计划。
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行支出',
      amountCents: 120000,
      expectedFrom: DateTime(2026, 12, 8),
      expectedTo: DateTime(2026, 12, 11),
    );
    await _pumpCalendar(tester, session);

    // 默认是多日视图。
    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsOneWidget,
    );

    // 点一下换到日历，再点换到列表，再点回到多日。
    await tester.tap(
      find.byKey(const ValueKey('planning-calendar-view-switch')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('planning-calendar-month')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('planning-calendar-view-switch')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('planning-calendar-list')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('planning-calendar-view-switch')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsOneWidget,
    );

    // 不再有展开视图的小菜单。
    expect(find.byKey(const ValueKey('planning-view-list')), findsNothing);
    expect(find.byKey(const ValueKey('planning-view-calendar')), findsNothing);

    // tooltip 直接写「切换到日历」，不随当前视图变。
    expect(find.byTooltip('切换到日历'), findsOneWidget);
  });

  testWidgets('PCV-06 日历里的流水合计与账本口径一致', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 5, 19),
      description: '聚餐',
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 300000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 6, 10),
      description: '工资',
    );

    final ledger = _ledger(session);
    expect(ledger.actualIncomeCents, 300000);
    expect(ledger.actualExpenseCents, 56000);
  });
}
