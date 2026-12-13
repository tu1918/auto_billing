// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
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

  testWidgets('BP-10 预算卡显示专项目标让出、实际可花与今日还能花', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 800000,
      anchorDate: DateTime(2026, 11, 1),
    );
    // 目标 5 万、到 2027-09-22 约 10 期 → 日常月留 5000。
    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 100000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.reservedForPlansCents, 500000);
    expect(envelope.spendableCents, 300000);
    // 11-22 含今天剩 9 天：200000 ~/ 9 = 22222。
    expect(find.text('为专项目标预留'), findsOneWidget);
    expect(find.text('实际可花'), findsOneWidget);
    expect(find.text('今日还能花'), findsOneWidget);
    expect(find.textContaining('5000.00'), findsWidgets);
    expect(find.textContaining('3000.00'), findsWidgets);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('budget-daily:${envelope.planId}')),
        matching: find.textContaining('222.22'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('BP-11 新建预算可选双向结转并关闭动态日均', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('budget-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), '1000');
    await tester.tap(find.byKey(const ValueKey('budget-rollover')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('超支也带到下一期').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('budget-pacing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('budget-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.rolloverPolicy, BudgetRolloverPolicy.carryBoth);
    expect(envelope.dailyPacingEnabled, isFalse);
    expect(find.text('今日还能花'), findsNothing);
  });

  testWidgets('BP-12 修订对话框切换结转三档', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(
        ValueKey('budget-menu:${session.budgetNow.envelopes.single.planId}'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('修订预算'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('budget-revise-rollover')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('超支也带到下一期').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('budget-revise-save')));
    await tester.pumpAndSettle();

    expect(
      session.budgetNow.envelopes.single.rolloverPolicy,
      BudgetRolloverPolicy.carryBoth,
    );
  });

  testWidgets('BP-21 收入联动显示参考上限并能一键套用', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 11, 1),
      incomeLinked: true,
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1200000,
      expectedAt: DateTime(2026, 11, 25),
      commitment: CommitmentKind.committed,
    );
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('budget-income-reference')),
      findsOneWidget,
    );
    expect(find.textContaining('12000.00'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('budget-income-apply')));
    await tester.pumpAndSettle();
    // 软约束只改额度：本期基础额度变成参考上限 12000。
    expect(session.budgetNow.envelopes.single.allocatedCents, 1200000);
  });

  testWidgets('BP-22 收入联动没有已承诺收入时提示先录入收入计划', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 11, 1),
      incomeLinked: true,
    );
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('budget-income-missing')), findsOneWidget);
    expect(find.byKey(const ValueKey('budget-income-apply')), findsNothing);
  });
}
