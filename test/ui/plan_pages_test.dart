// test/ui/plan_pages_test.dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/widgets/planning_entry_dialog.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<GlobalKey<PlanningOverviewPageState>> pumpOverview(
  WidgetTester tester,
  LedgerSession session,
) async {
  usePhoneHeight(tester);
  final key = GlobalKey<PlanningOverviewPageState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PlanningOverviewPage(key: key, session: session),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 12; attempt++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -280),
    );
    await tester.pumpAndSettle();
  }
  if (finder.evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('PLP-01 联合规划列表平级显示日常预算与计划', (tester) async {
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 1000000,
    );
    await pumpOverview(tester, session);

    await reveal(tester, find.byKey(ValueKey('plan-card:$planId')));
    expect(find.text('所有计划'), findsOneWidget);
    expect(find.byKey(ValueKey('plan-card:$planId')), findsOneWidget);
    // 页内不再保留创建入口，统一走底部托盘。
    expect(find.byKey(const ValueKey('plan-add')), findsNothing);
    expect(find.byKey(const ValueKey('planning-add-plan')), findsNothing);
  });

  testWidgets('PLP-01b 规划页顶上选时间范围，选次月后整个区间跟着换', (tester) async {
    final (session, _) = await planningSession();
    await pumpOverview(tester, session);

    expect(
      find.byKey(const ValueKey('planning-range-selector')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-nextMonth')));
    await tester.pumpAndSettle();
    // 页面顶上的药丸换成次月；图里不再重复一遍月份字样。
    expect(find.text('12月1日 – 12月31日'), findsWidgets);
  });

  testWidgets('PLP-02 独立计划页按目标日计算每月需留', (tester) async {
    final (session, _) = await planningSession();
    final key = await pumpOverview(tester, session);

    key.currentState!.openPlanEditor();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-create-savingPlan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-editor-page')), findsOneWidget);
    expect(find.text('参考收支日历'), findsOneWidget);
    expect(find.textContaining('例如'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '明年项目',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('plan-editor-end')));
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-end')),
      '2027-09-22',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('plan-editor-target')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-target')),
      '50000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-initial-saved')),
      '10000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final funding = session.planning.fundings.single;
    expect(funding.needCents, 5000000);
    expect(funding.savedCents, 1000000);
    expect(funding.monthlyContributionCents, 400000);
    final createdId = session.planView.summaries.single.plan.id;
    await reveal(tester, find.byKey(ValueKey('plan-card:$createdId')));
    expect(find.byKey(ValueKey('plan-card:$createdId')), findsOneWidget);
  });

  testWidgets('PLP-02b 支出目标逐笔添加明细并自动汇总', (tester) async {
    final (session, _) = await planningSession();
    final key = await pumpOverview(tester, session);

    key.currentState!.openPlanEditor();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-create-expensePlan')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '日本旅行',
    );
    await tester.tap(find.text('支出目标'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('expense-plan-add-item')),
      180,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.tap(find.byKey(const ValueKey('expense-plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-title')),
      '机票',
    );
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-amount')),
      '3000',
    );
    await tester.tap(find.byKey(const ValueKey('budget-item-confirm')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('expense-plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-title')),
      '酒店',
    );
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-amount')),
      '4000',
    );
    await tester.tap(find.byKey(const ValueKey('budget-item-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('机票'), findsWidgets);
    expect(find.text('酒店'), findsWidgets);
    expect(find.text('¥ 7000.00'), findsWidgets);
    expect(find.text('参考收支日历'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final summary = session.planView.summaries.single;
    expect(summary.plan.spec.title, '日本旅行');
    expect(summary.plan.spec.targetCents, isNull);
    expect(summary.totalOutCents, 700000);
    expect(session.planning.flows.map((flow) => flow.spec.title).toSet(), {
      '机票',
      '酒店',
    });
  });

  testWidgets('PLP-02c 按月攒钱反推预计达成日', (tester) async {
    final (session, _) = await planningSession();
    final key = await pumpOverview(tester, session);

    key.currentState!.openPlanEditor();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-create-savingPlan')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '应急储备',
    );
    await tester.tap(find.text('按月攒'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-periodic')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-target')),
      '30000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-periodic')),
      '2500',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-initial-saved')),
      '5000',
    );
    await tester.pumpAndSettle();

    await tester.fling(find.byType(ListView), const Offset(0, 700), 1200);
    await tester.pumpAndSettle();
    expect(find.textContaining('2027-09-22'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final spec = session.planView.summaries.single.plan.spec;
    expect(spec.periodicSaveCents, 250000);
    expect(spec.endAt, isNull);
    expect(session.planning.savedByPlan.values.single, 500000);
  });

  testWidgets('PLP-03 点卡片进详情：显示资金拆解，可记留存、移出成员、结束计划', (tester) async {
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '日本旅行',
        startAt: DateTime(2027, 1, 20),
        endAt: DateTime(2027, 1, 27),
        targetCents: 2000000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
    );
    final flowId = await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 300000,
      expectedAt: DateTime(2027, 1, 20),
      planId: planId,
    );

    await pumpOverview(tester, session);
    await reveal(tester, find.byKey(ValueKey('plan-card:$planId')));
    await tester.tap(find.byKey(ValueKey('plan-card:$planId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-member-add')), findsOneWidget);

    expect(find.text('所需总额'), findsOneWidget);
    expect(find.textContaining('20000.00'), findsWidgets);
    expect(find.text('机票'), findsOneWidget);

    // 记一笔留存。
    await tester.tap(find.byKey(const ValueKey('plan-adjust-saved')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-saved-amount')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-saved-save')));
    await tester.pumpAndSettle();
    expect(session.planning.savedByPlan[planId], 500000);

    // 有未结成员时不能直接结束。
    await tester.tap(find.byKey(const ValueKey('plan-detail-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-close-confirm')));
    await tester.pumpAndSettle();
    // 弹出「还有未结成员」的二次选择，这里先取消。
    expect(find.text('还有未结成员'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.planning.planById(planId)!.closed, isFalse);

    // 移出成员。
    await tester.tap(find.byKey(ValueKey('plan-member-menu:$flowId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出计划'));
    await tester.pumpAndSettle();
    expect(
      session.planning.flows.firstWhere((f) => f.spec.id == flowId).planId,
      isNull,
    );

    // 没有未结成员后可以结束，留存不再保留在资金推导里。
    await tester.tap(find.byKey(const ValueKey('plan-detail-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-close-confirm')));
    await tester.pumpAndSettle();
    expect(session.planning.planById(planId)!.closed, isTrue);
    expect(session.planning.fundingOf(planId), isNull);
  });

  testWidgets('PLP-04 支出型按期直付不显示留存入口', (tester) async {
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '换手机',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2026, 12, 31),
        targetCents: 1200000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    await pumpOverview(tester, session);
    await reveal(tester, find.byKey(ValueKey('plan-card:$planId')));
    await tester.tap(find.byKey(ValueKey('plan-card:$planId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-adjust-saved')), findsNothing);
  });

  testWidgets('PLP-06 已结束计划在独立筛选中查看', (tester) async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '旧目标',
        targetCents: 100000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 100000,
    );
    await plans.close(id);

    await pumpOverview(tester, session);
    await reveal(tester, find.byKey(ValueKey('plan-card:$id')));
    expect(find.byKey(ValueKey('plan-card:$id')), findsOneWidget);
    expect(find.text('已完成'), findsWidgets);
  });

  testWidgets('PLP-10 滚动预测卡复用当前日历月份并显示缺口角标', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)
        .call(name: '零钱', type: AccountType.cash, openingBalanceCents: 2000000);
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '日本旅行',
        startAt: DateTime(2026, 12, 20),
        endAt: DateTime(2027, 1, 10),
        targetCents: 2000000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
      initialSavedCents: 2000000,
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '机票酒店',
      amountCents: 2500000,
      expectedAt: DateTime(2026, 12, 20),
      planId: planId,
    );
    await pumpOverview(tester, session);

    expect(find.text('分配与滚动预测'), findsNothing);
    expect(find.textContaining('自由现金池'), findsOneWidget);
    expect(find.byKey(const ValueKey('forecast-window-30')), findsNothing);
    expect(find.byKey(const ValueKey('forecast-window-90')), findsNothing);
    expect(find.byKey(const ValueKey('forecast-window-365')), findsNothing);
    // 超出留存 5000 的缺口角标。
    await reveal(tester, find.byKey(ValueKey('plan-card:$planId')));
    expect(find.byKey(ValueKey('plan-conclusion:$planId')), findsOneWidget);
    expect(find.textContaining('缺口'), findsWidgets);
  });

  testWidgets('PLP-11 一次性收支录入有已承诺开关，默认关', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    PlanningEntryInput? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  captured = await showPlanningEntryDialog(
                    context,
                    view: session.view,
                    now: session.now,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('planning-title')),
      '旅行订金',
    );
    await tester.enterText(
      find.byKey(const ValueKey('planning-amount')),
      '300',
    );
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(captured, isNotNull);
    expect(captured!.committed, isFalse);

    // 再开一次，打开已承诺开关后保存。
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('planning-title')), '房租');
    await tester.enterText(
      find.byKey(const ValueKey('planning-amount')),
      '2000',
    );
    await tester.tap(find.byKey(const ValueKey('planning-committed')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(captured!.committed, isTrue);
  });

  testWidgets('PLP-12 规划汇总一卡、图另一卡，没有预算时不再出现预算卡', (tester) async {
    final (session, _) = await planningSession();
    await pumpOverview(tester, session);

    final summaryCard = find.byKey(
      const ValueKey('planning-summary-calendar-card'),
    );
    final budgetCard = find.byKey(const ValueKey('planning-budget-card'));
    expect(summaryCard, findsOneWidget);
    expect(budgetCard, findsNothing);
    expect(
      find.descendant(of: summaryCard, matching: find.text('规划')),
      findsNothing,
    );
    // 净收支已经拿掉：计划看未完成的钱，流水看已发生的钱。
    expect(
      find.descendant(of: summaryCard, matching: find.text('净收支')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-summary-plan-title')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-summary-flow-title')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('未完成支出')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('未完成收入')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('总收入')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('总支出')),
      findsOneWidget,
    );
    final counts = find.byKey(const ValueKey('planning-plan-counts'));
    expect(counts, findsOneWidget);
    expect(
      find.descendant(of: counts, matching: find.text('已完成')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: counts, matching: find.text('逾期')),
      findsOneWidget,
    );
    // 图单独一张卡片，不再和计划 / 流水汇总挤在同一张卡里。
    expect(
      find.descendant(
        of: summaryCard,
        matching: find.byKey(const ValueKey('planning-calendar-card')),
      ),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('planning-add-plan')), findsNothing);
    expect(find.byKey(const ValueKey('plan-add')), findsNothing);
    expect(find.byKey(const ValueKey('plan-add-budget')), findsNothing);
  });

  testWidgets('PLP-16 金额总览按计划与流水两个角度摆，不再出现净收支', (tester) async {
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
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行支出',
      amountCents: 120000,
      expectedAt: DateTime(2026, 12, 20),
    );
    await pumpOverview(tester, session);

    // 默认区间是本周；切到本月，12 月的流水与计划才都在区间里。
    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-month')));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('planning-summary-calendar-card'));
    expect(find.descendant(of: card, matching: find.text('净收支')), findsNothing);

    // 流水：已发生的钱。
    expect(
      find.descendant(of: card, matching: find.text('总收入')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('总支出')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('¥ 3000.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('¥ 560.00')),
      findsOneWidget,
    );

    // 计划：还没做完的钱。
    expect(
      find.descendant(of: card, matching: find.text('未完成支出')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('¥ 1200.00')),
      findsOneWidget,
    );

    final counts = find.byKey(const ValueKey('planning-plan-counts'));
    expect(counts, findsOneWidget);
    expect(
      find.descendant(of: counts, matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('PLP-17 预算是额度，不算完成也不算逾期', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    // 12 月第一周的总预算：周期已过，并且超支。
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.week,
      scope: BudgetScope.total,
      allocatedCents: 1000,
      anchorDate: DateTime(2026, 12, 1),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 50000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 3, 19),
      description: '聚餐',
    );
    // 一笔到期没做完的期次。
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '拖掉的账单',
      amountCents: 30000,
      expectedAt: DateTime(2026, 12, 5),
    );
    await pumpOverview(tester, session);

    final counts = find.byKey(const ValueKey('planning-plan-counts'));
    expect(counts, findsOneWidget);
    expect(
      find.descendant(of: counts, matching: find.text('期次与目标')),
      findsOneWidget,
    );
    // 逾期 1、共 1：超支的预算一条都不算。
    expect(
      find.descendant(of: counts, matching: find.text('1')),
      findsNWidgets(2),
    );
    expect(find.descendant(of: counts, matching: find.text('2')), findsNothing);
    expect(
      find.descendant(of: counts, matching: find.text('预算 1 个')),
      findsOneWidget,
    );
  });

  testWidgets('PLP-13 计划独立筛选，点击展开后显示编辑入口', (tester) async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final savingId = await plans.create(
      PlanSpec(
        title: '备用金',
        targetCents: 100000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    final spendingId = await plans.create(
      PlanSpec(
        title: '电脑采购',
        targetCents: 800000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    await pumpOverview(tester, session);
    await reveal(tester, find.byKey(const ValueKey('plan-filter-income')));

    await tester.tap(find.byKey(const ValueKey('plan-filter-income')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('plan-card:$savingId')), findsOneWidget);
    expect(find.byKey(ValueKey('plan-card:$spendingId')), findsNothing);

    final card = find.byKey(ValueKey('plan-card:$savingId'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-member-add')), findsOneWidget);
  });

  testWidgets('PLP-15b 规划页关闭今日可用后立即生效', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 12, 1),
      dailyPaceCents: 5000,
    );
    final envelope = session.budgetNow.envelopes.single;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: PlanningOverviewPage(
              session: session,
              onChanged: () => setState(() {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await reveal(tester, find.text('今日可用 ¥ 50.00'));
    expect(find.text('今日可用 ¥ 50.00'), findsOneWidget);

    final row = find.byKey(
      ValueKey(
        'budget-row:${envelope.planId}:'
        '${envelope.periodStart.microsecondsSinceEpoch}',
      ),
    );
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('budget-revise-pacing')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('budget-revise-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('今日可用'), findsNothing);
    expect(session.budgetNow.envelopes.single.dailyPacingEnabled, isFalse);
  });

  testWidgets('PLP-14 长按计划执行编辑与结束操作', (tester) async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '旧名称',
        targetCents: 100000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await pumpOverview(tester, session);
    final card = find.byKey(ValueKey('plan-card:$id'));
    await reveal(tester, card);

    await tester.longPress(card);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-action-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-action-close')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-action-edit')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '新名称',
    );
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();
    expect(session.planView.summaryById(id)!.plan.spec.title, '新名称');

    await tester.longPress(find.byKey(ValueKey('plan-card:$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-action-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-close-confirm')));
    await tester.pumpAndSettle();
    expect(session.planning.planById(id)!.closed, isTrue);
  });
}
