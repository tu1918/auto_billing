// test/ui/plan_pages_test.dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/widgets/planning_entry_dialog.dart';
import 'package:flowledger/ui/pages/planning_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> pumpOverview(WidgetTester tester, LedgerSession session) async {
  usePhoneHeight(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: PlanningOverviewPage(session: session)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    260,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('PLP-01 联合规划列表平级显示日常预算与计划', (tester) async {
    final (session, _) = await planningSession();
    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 1000000,
    );
    await pumpOverview(tester, session);

    await reveal(tester, find.byKey(const ValueKey('plan-add')));
    expect(find.text('计划'), findsOneWidget);
    expect(find.text('明年项目'), findsOneWidget);
    // 外部 1 万 + 10 期 → 日常月留 4000。
    expect(find.textContaining('4000.00'), findsWidgets);
    expect(find.byKey(const ValueKey('plan-add')), findsOneWidget);
  });

  testWidgets('PLP-02 独立计划页按目标日计算每月需留', (tester) async {
    final (session, _) = await planningSession();
    await pumpOverview(tester, session);

    await reveal(tester, find.byKey(const ValueKey('plan-add')));
    await tester.tap(find.byKey(const ValueKey('plan-add')));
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
    expect(find.text('明年项目'), findsOneWidget);
  });

  testWidgets('PLP-02b 旅行计划逐笔添加支出并自动汇总', (tester) async {
    final (session, _) = await planningSession();
    await pumpOverview(tester, session);

    await reveal(tester, find.byKey(const ValueKey('plan-add')));
    await tester.tap(find.byKey(const ValueKey('plan-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '日本旅行',
    );
    await tester.tap(find.text('支出计划'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-add-item')),
      180,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.tap(find.byKey(const ValueKey('plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('plan-item-title')), '机票');
    await tester.enterText(
      find.byKey(const ValueKey('plan-item-amount')),
      '3000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-item-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('plan-item-title')), '酒店');
    await tester.enterText(
      find.byKey(const ValueKey('plan-item-amount')),
      '4000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-item-save')));
    await tester.pumpAndSettle();

    expect(find.text('机票'), findsWidgets);
    expect(find.text('酒店'), findsWidgets);
    expect(find.text('¥ 7000.00'), findsWidgets);
    expect(find.text('参考收支日历'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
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
    await pumpOverview(tester, session);

    await reveal(tester, find.byKey(const ValueKey('plan-add')));
    await tester.tap(find.byKey(const ValueKey('plan-add')));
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
    expect(find.byKey(ValueKey('plan-expanded:$planId')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('plan-members:$planId')));
    await tester.pumpAndSettle();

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
    await tester.tap(find.byKey(ValueKey('plan-members:$planId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-adjust-saved')), findsNothing);
  });

  testWidgets('PLP-05 未来收支页只列未归组的即将发生项，支持加入计划；待确认照旧全量', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session)
        .create(PlanSpec(title: '日本旅行'));
    final planning = PlanningUseCase(session: session);
    final groupedId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 300000,
      expectedAt: DateTime(2026, 12, 10),
      planId: planId,
    );
    final overdueId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '已逾期签证费',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 10),
      planId: planId,
    );
    final freeId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '体检',
      amountCents: 80000,
      expectedAt: DateTime(2026, 12, 12),
    );

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();

    // 归属到规划的即将发生项不在未归组列表里；待确认与未归组项都在。
    expect(find.byKey(ValueKey('planning-flow:$groupedId')), findsNothing);
    expect(find.byKey(ValueKey('planning-flow:$overdueId')), findsOneWidget);
    expect(find.byKey(ValueKey('planning-flow:$freeId')), findsOneWidget);

    // 长按「加入计划」把体检加入日本旅行后，从即将发生消失。
    await tester.longPress(find.byKey(ValueKey('planning-flow:$freeId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入计划'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本旅行').last);
    await tester.pumpAndSettle();

    expect(
      session.planning.flows.firstWhere((f) => f.spec.id == freeId).planId,
      planId,
    );
    expect(find.byKey(ValueKey('planning-flow:$freeId')), findsNothing);
  });

  testWidgets('PLP-05b 周期收入以一个计划展示，并可编辑整条规则', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    final ruleId = await planning.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      firstDueAt: DateTime(2026, 12, 1),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      endDate: DateTime(2027, 3, 1),
    );
    final occurrences = session.planning.flows
        .where((flow) => flow.spec.sourceRuleId == ruleId)
        .toList();
    expect(occurrences.length, greaterThan(1));

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('planning-rule:$ruleId')), findsOneWidget);
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('planning-flow:${occurrence.spec.id}')),
        findsNothing,
      );
    }

    await tester.tap(find.byKey(ValueKey('planning-rule:$ruleId')));
    await tester.pumpAndSettle();
    expect(find.text('周期计划详情'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('planning-detail-edit')));
    await tester.pumpAndSettle();

    expect(find.text('编辑周期计划'), findsWidgets);
    expect(
      find.descendant(of: find.byType(Form), matching: find.text('重复')),
      findsNothing,
    );
    expect(find.text('重复频率'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('planning-title')),
      '调整后工资',
    );
    await tester.enterText(
      find.byKey(const ValueKey('planning-amount')),
      '12000',
    );
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();

    final rule = session.planning.ruleById(ruleId)!;
    expect(rule.versions.length, 2);
    expect(rule.versions.last.title, '调整后工资');
    expect(rule.versions.last.amount.expectedCents, 1200000);
    expect(
      find.byKey(const ValueKey('planning-record-detail')),
      findsOneWidget,
    );
    expect(find.text('调整后工资'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('planning-rule:$ruleId')), findsOneWidget);
    expect(find.text('调整后工资'), findsOneWidget);
  });

  testWidgets('PLP-05bb 编辑一次性计划不再冒充周期计划', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 139800,
      expectedAt: DateTime(2026, 12, 30),
      categoryId: 'cat:expense.other',
    );
    final flow = session.planning.flows.single;

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('planning-flow:${flow.spec.id}'));
    await reveal(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-detail-edit')));
    await tester.pumpAndSettle();

    expect(find.text('编辑计划收支'), findsWidgets);
    expect(find.text('编辑周期计划'), findsNothing);
    expect(find.text('重复'), findsNothing);
    expect(find.text('已承诺'), findsOneWidget);
  });

  testWidgets('PLP-05c 已跳过的周期工资可以在详情里删除且不影响其他期次', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    final ruleId = await planning.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      firstDueAt: DateTime(2026, 12, 1),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      endDate: DateTime(2027, 3, 1),
    );
    final skipped = session.planning.flows
        .where((flow) => flow.spec.sourceRuleId == ruleId)
        .first;
    final skippedId = skipped.spec.id;
    await planning.skipFutureFlow(skippedId);

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('planning-flow:$skippedId'));
    await tester.scrollUntilVisible(
      row,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('规划记录详情'), findsOneWidget);
    expect(find.text('已跳过'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('planning-detail-delete')));
    await tester.pumpAndSettle();
    expect(find.text('删除后，这条计划收支不会补回，也不会影响真实流水和账户余额。是否确认删除？'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('planning-flow-delete-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      session.planning.flows.where((flow) => flow.spec.id == skippedId),
      isEmpty,
    );
    expect(
      session.planning.flows.where((flow) => flow.spec.sourceRuleId == ruleId),
      isNotEmpty,
    );
    expect(find.byKey(ValueKey('planning-flow:$skippedId')), findsNothing);
  });

  testWidgets('PLP-05d 已跳过周期工资可在详情里撤销跳过', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    final ruleId = await planning.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      firstDueAt: DateTime(2026, 12, 1),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      endDate: DateTime(2027, 3, 1),
    );
    final skipped = session.planning.flows.firstWhere(
      (flow) => flow.spec.sourceRuleId == ruleId,
    );
    final skippedId = skipped.spec.id;
    await planning.skipFutureFlow(skippedId);

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('planning-flow:$skippedId'));
    await tester.scrollUntilVisible(
      row,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('已跳过'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('planning-detail-undo-skip')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('planning-detail-undo-skip')));
    await tester.pumpAndSettle();

    final restored = session.planning.flows.singleWhere(
      (flow) => flow.spec.id == skippedId,
    );
    expect(restored.state, isNot(FutureFlowState.skipped));
    expect(find.byKey(const ValueKey('planning-record-detail')), findsNothing);
  });

  testWidgets('PLP-05e 已跳过周期工资的长按菜单区分撤销和删除', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    final ruleId = await planning.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      firstDueAt: DateTime(2026, 12, 1),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      endDate: DateTime(2027, 3, 1),
    );
    final skipped = session.planning.flows.firstWhere(
      (flow) => flow.spec.sourceRuleId == ruleId,
    );
    final skippedId = skipped.spec.id;
    await planning.skipFutureFlow(skippedId);

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('planning-flow:$skippedId'));
    await tester.scrollUntilVisible(
      row,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.longPress(row);
    await tester.pumpAndSettle();

    expect(find.text('撤销跳过'), findsOneWidget);
    expect(find.text('删除规划记录'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('planning-flow-action-undo-skip')),
    );
    await tester.pumpAndSettle();

    expect(
      session.planning.flows
          .singleWhere((flow) => flow.spec.id == skippedId)
          .state,
      isNot(FutureFlowState.skipped),
    );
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
    await reveal(tester, find.byKey(const ValueKey('plan-filter-closed')));
    expect(find.text('旧目标'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('plan-filter-closed')));
    await tester.pumpAndSettle();
    expect(find.text('旧目标'), findsOneWidget);
  });

  testWidgets('PLP-10 滚动预测卡复用规划区间并显示缺口角标', (tester) async {
    final (session, _) = await planningSession();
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
    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-year')));
    await tester.pumpAndSettle();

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

  testWidgets('PLP-12 规划汇总与日历同卡，预算只保留消费指导信息', (tester) async {
    final (session, _) = await planningSession();
    await pumpOverview(tester, session);

    final summaryCard = find.byKey(
      const ValueKey('planning-summary-calendar-card'),
    );
    final budgetCard = find.byKey(const ValueKey('planning-budget-card'));
    expect(summaryCard, findsOneWidget);
    expect(
      find.descendant(of: summaryCard, matching: find.text('规划')),
      findsNothing,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('净收支')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: summaryCard,
        matching: find.byKey(const ValueKey('planning-calendar-card')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: budgetCard, matching: find.textContaining('已承诺')),
      findsNothing,
    );
    expect(
      find.descendant(of: budgetCard, matching: find.textContaining('预计')),
      findsNothing,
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
    await plans.create(
      PlanSpec(
        title: '电脑采购',
        targetCents: 800000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    await pumpOverview(tester, session);
    await reveal(tester, find.byKey(const ValueKey('plan-filter-saving')));

    await tester.tap(find.byKey(const ValueKey('plan-filter-saving')));
    await tester.pumpAndSettle();
    expect(find.text('备用金'), findsOneWidget);
    expect(find.text('电脑采购'), findsNothing);

    final card = find.byKey(ValueKey('plan-card:$savingId'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('plan-expanded:$savingId')), findsOneWidget);
    expect(find.byKey(ValueKey('plan-edit:$savingId')), findsOneWidget);
  });

  testWidgets('PLP-15a 规划页创建预算会保存目标日均', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await pumpOverview(tester, session);

    await tester.tap(find.byKey(const ValueKey('plan-add-budget')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), '2000');
    await tester.enterText(find.byKey(const ValueKey('budget-pace')), '50');
    await tester.tap(find.byKey(const ValueKey('budget-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.dailyPaceCents, 5000);
    expect(find.text('今日可用 ¥ 50.00'), findsOneWidget);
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
          builder: (context, setState) => PlanningOverviewPage(
            session: session,
            onChanged: () => setState(() {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('今日可用 ¥ 50.00'), findsOneWidget);

    final row = find.byKey(
      ValueKey(
        'budget-row:${envelope.planId}:'
        '${envelope.periodStart.microsecondsSinceEpoch}',
      ),
    );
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
