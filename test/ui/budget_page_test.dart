// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/budget_page.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('BP-01 预算页显示实际、承诺、预计和可用金额', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '已计划支出',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 28),
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '可能支出',
      amountCents: 20000,
      expectedAt: DateTime(2026, 11, 29),
      commitment: CommitmentKind.discretionary,
    );

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('预算'), findsOneWidget);
    expect(find.text('本月总支出'), findsOneWidget);
    expect(find.text('已用'), findsOneWidget);
    expect(find.text('已承诺'), findsOneWidget);
    expect(find.text('预计'), findsOneWidget);
    expect(find.text('可用'), findsOneWidget);
    expect(find.text('扣除承诺后可用'), findsOneWidget);
    expect(find.textContaining('2000.00'), findsWidgets);
    expect(find.textContaining('800.00'), findsWidgets);
    expect(find.textContaining('500.00'), findsWidgets);
    expect(find.textContaining('200.00'), findsWidgets);
    expect(find.byKey(const ValueKey('budget-add')), findsOneWidget);
  });

  testWidgets('BP-02 预算入口在规划页签里', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('预算'), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-open-budget')), findsOneWidget);
  });

  testWidgets('BP-03 预算卡菜单可以修订额度', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
    );

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('budget-menu:id-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修订预算'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('budget-revise-amount')),
      '1500.00',
    );
    await tester.tap(find.byKey(const ValueKey('budget-revise-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.allocatedCents, 150000);
    expect(find.textContaining('1500.00'), findsWidgets);
  });

  testWidgets('BP-04 规划总览显示超支告警', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 150000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('budget-overspent-alert')),
      findsOneWidget,
    );
    expect(find.text('有 1 条预算已超支'), findsOneWidget);
  });

  testWidgets('BP-05 自定义月周期保留当天锚点', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('budget-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('budget-period')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义').last);
    await tester.pumpAndSettle();

    // 间隔默认 2，改为 1：每月从今天（11-22）到下月 21 号。
    await tester.enterText(find.byKey(const ValueKey('budget-interval')), '1');
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), '100');
    await tester.tap(find.byKey(const ValueKey('budget-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodInterval, 1);
    expect(envelope.periodStart, DateTime(2026, 11, 22));
    expect(envelope.periodEnd, DateTime(2026, 12, 22));
  });
}
