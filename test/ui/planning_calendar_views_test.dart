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
      occurredAt: DateTime(2026, 12, 5, 19),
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

    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('planning-calendar-list')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('planning-calendar-card')), findsNothing);
    expect(find.byKey(const ValueKey('planning-calendar-month')), findsNothing);
    // 列表里日期是骨架，不提供「收起日期」。
    expect(
      find.byKey(const ValueKey('planning-calendar-collapse')),
      findsNothing,
    );

    // 有收支的日子、有计划的日子都占一组；两样都没有的日子不占行。
    expect(
      find.byKey(const ValueKey('planning-calendar-day:2026-12-05')),
      findsOneWidget,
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
      const ValueKey('planning-calendar-day-head:2026-12-05'),
    );
    final dateText = find.descendant(
      of: head,
      matching: find.text('12月5日 – 周六'),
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

    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();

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

  testWidgets('PCV-04 多日视图收起日期后，只剩金额与色带', (tester) async {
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
    await tester.tap(find.byKey(const ValueKey('planning-calendar-collapse')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('planning-calendar-dates')), findsNothing);
    // 金额汇总与色带都不受影响。
    expect(
      find.byKey(const ValueKey('planning-day:2026-12-05')),
      findsOneWidget,
    );
    expect(find.textContaining('560'), findsOneWidget);
  });

  testWidgets('PCV-05 日历收起日期后，格子里只剩净收支', (tester) async {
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
    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();

    final cell = find.byKey(
      const ValueKey('planning-calendar-cell:2026-12-05'),
    );
    expect(find.descendant(of: cell, matching: find.text('5')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('planning-calendar-collapse')));
    await tester.pumpAndSettle();

    expect(find.descendant(of: cell, matching: find.text('5')), findsNothing);
    expect(
      find.descendant(of: cell, matching: find.text('−¥560')),
      findsOneWidget,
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

    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('planning-calendar-list')),
      findsOneWidget,
    );

    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-calendar-collapse')));
    await tester.pumpAndSettle();
    // 收起日期后的日历也摆得下；没有任何 RenderFlex 溢出。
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

    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();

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
