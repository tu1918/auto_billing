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

Future<void> _pumpCalendar(
  WidgetTester tester,
  LedgerSession session,
) async {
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

void main() {
  testWidgets('PCV-01 日视图按天展示：每天一列并给出当天汇总', (tester) async {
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
    expect(
      find.byKey(const ValueKey('planning-calendar-weeks')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-month')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-day:2026-12-05')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-dates')),
      findsOneWidget,
    );
  });

  testWidgets('PCV-02 切到周视图：按周聚合，本周计划只列一次', (
    tester,
  ) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行支出',
      amountCents: 120000,
      expectedFrom: DateTime(2026, 12, 8),
      expectedTo: DateTime(2026, 12, 9),
    );
    await _pumpCalendar(tester, session);

    await tester.tap(find.text('周'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('planning-calendar-weeks')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsNothing,
    );
    // 12 月第一周从 11 月 30 日（周一）开始。
    expect(
      find.byKey(const ValueKey('planning-calendar-week:2026-11-30')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-agenda:2026-12-08')),
      findsOneWidget,
    );
    expect(find.text('旅行支出'), findsWidgets);
  });

  testWidgets('PCV-03 切到月视图：铺开月历格子，一天一格', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await _pumpCalendar(tester, session);

    await tester.tap(find.text('月'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('planning-calendar-month')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-weeks')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-cell:2026-12-05')),
      findsOneWidget,
    );
    // 12 月 1 日是周二，格子从 11 月 30 日排起。
    expect(
      find.byKey(const ValueKey('planning-calendar-cell:2026-11-30')),
      findsOneWidget,
    );
  });

  testWidgets('PCV-04 收起日期：日期字样折起来，金额和计划还在', (tester) async {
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

    expect(
      find.byKey(const ValueKey('planning-calendar-dates')),
      findsNothing,
    );
    // 金额汇总与色带都不受影响。
    expect(
      find.byKey(const ValueKey('planning-day:2026-12-05')),
      findsOneWidget,
    );
    expect(find.textContaining('560'), findsOneWidget);
  });

  testWidgets('PCV-05 月视图收起日期后，格子里只剩金额', (tester) async {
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
    await tester.tap(find.text('月'));
    await tester.pumpAndSettle();

    final cell = find.byKey(const ValueKey('planning-calendar-cell:2026-12-05'));
    expect(
      find.descendant(of: cell, matching: find.text('5')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('planning-calendar-collapse')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: cell, matching: find.text('5')),
      findsNothing,
    );
    expect(
      find.descendant(of: cell, matching: find.text('¥560')),
      findsOneWidget,
    );
  });

  testWidgets('PCV-07 窄屏下三种粒度都不溢出', (tester) async {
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

    for (final label in const ['周', '月']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('planning-calendar-collapse')),
      );
      await tester.pumpAndSettle();
    }
    // 收起的两种粒度都摆得下；没有任何 RenderFlex 溢出。
    expect(
      find.byKey(const ValueKey('planning-calendar-month')),
      findsOneWidget,
    );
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
