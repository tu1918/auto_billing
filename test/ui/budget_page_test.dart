// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/budget_transfer.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/funding_allocation.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_transfer.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/budget_entry_plan_adapter.dart';
import 'package:flowledger/ui/pages/budget_page.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/widgets/budget_entry_dialog.dart';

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
      occurredAt: DateTime(2026, 11, 22),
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
    expect(find.textContaining('支出 · 本月 总计'), findsOneWidget);
    expect(find.textContaining('800.00 / ¥ 2000.00'), findsOneWidget);
    expect(find.textContaining('2000.00'), findsWidgets);
    expect(find.textContaining('800.00'), findsWidgets);
    expect(find.byKey(const ValueKey('budget-add')), findsOneWidget);
  });

  testWidgets('BP-02 规划页签不再有页内创建入口，也不再有创建预算', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('plan-add-budget')), findsNothing);
    expect(find.byKey(const ValueKey('planning-add-plan')), findsNothing);
    expect(find.byKey(const ValueKey('plan-add')), findsNothing);
  });

  testWidgets('BP-03 点击预算项可以修订额度', (tester) async {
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

    await tester.tap(find.byKey(const ValueKey('budget-edit:id-0')));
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
      occurredAt: DateTime(2026, 11, 22),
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

  testWidgets('BP-10 预算卡把本月可用和今日可用拆成两条进度', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 800000,
      anchorDate: DateTime(2026, 11, 1),
    );
    // 目标 5 万、到 2027-09-22 约 10 期 → 日常月留 5000。
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await FundingAllocationUseCase(session: session).allocate(
      demandId: planId,
      source: SpendingAllowanceSource(budgetId),
      amountCents: 500000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2026, 12),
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
    expect(find.text('为计划安排'), findsOneWidget);
    expect(find.text('实际可花'), findsOneWidget);
    expect(find.text('本月预算'), findsOneWidget);
    expect(find.text('本月可用'), findsOneWidget);
    expect(find.text('今日预算'), findsOneWidget);
    expect(find.text('今日可用'), findsOneWidget);
    expect(find.textContaining('5000.00'), findsWidgets);
    expect(find.textContaining('3000.00'), findsWidgets);
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey('budget-daily-availability:${envelope.planId}'),
        ),
        matching: find.text('¥ 222.22'),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey('budget-period-availability:${envelope.planId}'),
        ),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey('budget-daily-availability:${envelope.planId}'),
        ),
        matching: find.byType(LinearProgressIndicator),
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
    expect(find.text('今日可用'), findsNothing);
  });

  testWidgets('BP-11b 今日消费会消耗今日可用进度', (tester) async {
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
      amountCents: 10000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22, 9),
    );

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.todayActualCents, 10000);
    expect(envelope.todayBudgetCents, 20000);
    final dailyBar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byKey(
          ValueKey('budget-daily-availability:${envelope.planId}'),
        ),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(dailyBar.value, closeTo(0.5, 0.001));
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
  testWidgets('BP-P01 创建预算时填写目标日均，卡片显示节奏追踪', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('budget-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), '2000');
    await tester.enterText(find.byKey(const ValueKey('budget-pace')), '50');
    await tester.tap(find.byKey(const ValueKey('budget-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.dailyPaceCents, 5000);
    expect(envelope.hasPace, isTrue);
    expect(find.text('节奏追踪 · 目标 ¥ 50.00/天'), findsOneWidget);
    expect(find.textContaining('低于节奏'), findsOneWidget);

    // 设置过目标日均后，再次编辑必须带回原值，不能把字段留空或丢节奏。
    await tester.tap(find.byKey(ValueKey('budget-edit:${envelope.planId}')));
    await tester.pumpAndSettle();
    final paceField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('budget-revise-pace')),
    );
    expect(paceField.controller!.text, '50.00');
    await tester.enterText(
      find.byKey(const ValueKey('budget-revise-amount')),
      '2500',
    );
    await tester.tap(find.byKey(const ValueKey('budget-revise-save')));
    await tester.pumpAndSettle();

    final revised = session.budgetNow.envelopes.single;
    expect(revised.allocatedCents, 250000);
    expect(revised.dailyPaceCents, 5000);
    expect(revised.hasPace, isTrue);
    await tester.tap(find.byKey(ValueKey('budget-edit:${revised.planId}')));
    await tester.pumpAndSettle();
    expect(find.text('编辑预算'), findsOneWidget);
  });

  testWidgets('BP-P02 预算调拨按钮弹出选择框', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 30000,
      categoryId: 'cat:expense.transport',
      anchorDate: DateTime(2026, 11, 1),
    );
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('budget-transfer-add')));
    await tester.pumpAndSettle();

    expect(find.text('预算调拨'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('budget-transfer-amount')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('budget-transfer-save')), findsOneWidget);
  });

  testWidgets('BP-P03 临时借调出现在未结清列表且补回后消失', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final foodPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    final transportPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 30000,
      categoryId: 'cat:expense.transport',
      anchorDate: DateTime(2026, 11, 1),
    );
    final transferCase = BudgetTransferUseCase(session: session);
    final borrowId = await transferCase.add(
      fromBudgetId: transportPlanId,
      toBudgetId: foodPlanId,
      amountCents: 5000,
      occurredAt: DateTime(2026, 11, 15),
      semantics: BudgetTransferSemantics.borrow,
    );
    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('budget-borrows-title')), findsOneWidget);
    expect(find.byKey(ValueKey('budget-borrow:$borrowId')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('budget-borrow-settle:$borrowId')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('budget-borrows-title')), findsNothing);
    final record = session.budgetTransfers.byId(borrowId);
    expect(record?.status, BudgetTransferStatus.settled);
    final envelopes = session.budgetNow.envelopes;
    final food = envelopes.firstWhere(
      (envelope) => envelope.categoryId == 'cat:expense.food',
    );
    final transport = envelopes.firstWhere(
      (envelope) => envelope.categoryId == 'cat:expense.transport',
    );
    expect(food.effectiveAllocatedCents, 80000);
    expect(transport.effectiveAllocatedCents, 30000);
  });

  testWidgets('BP-P04 统一预算卡可以从菜单关联已有流水', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: const BudgetEntryInput(
        direction: PlanDirection.outflow,
        period: BudgetPeriodUnit.month,
        scope: BudgetScope.total,
        allocatedCents: 100000,
      ),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22),
      counterparty: '便利店',
    );
    final txn = session.view.txns.single;

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('budget-menu:$nodeId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关联已有流水'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-link-amount')),
      '120',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-link-confirm')));
    await tester.pumpAndSettle();

    expect(session.planFunding.actualPaidByNode(nodeId), 12000);
    expect(session.planFunding.settlements.single.ledgerTxnId, txn.id);
  });
}
