import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/queries/plan_actual_transactions.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/application/usecases/plan_saving.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/plan_actual_transactions_page.dart';
import 'package:flowledger/ui/pages/plan_detail_page.dart';
import 'package:flowledger/ui/pages/plan_node_detail_page.dart';

import '../support/planning_test_support.dart';

Future<(LedgerSession, String)> sessionWithLinkedExpense() async {
  final (session, clock) = await planningSession(
    now: DateTime(2026, 12, 16, 12),
  );
  await ClaimAccountUseCase(session: session)(
    name: '日常账户',
    type: AccountType.cash,
    openingBalanceCents: 100000,
  );
  final account = session.view.accounts.single;
  clock.value = DateTime(2026, 12, 8, 12, 1);
  await AddTxnUseCase(session: session)(
    accountHint: account.displayName,
    amountCents: 8000,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: clock.value,
    counterparty: '房东',
    description: '12 月房租',
  );
  final txn = session.view.txnsOf().single;
  final planId = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: '房租计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 10000,
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      projection: const PlanBudgetStraightLineProjection(),
    ),
  );
  await PlanFundingUseCase(session: session)
      .linkExistingExpense(nodeId: planId.id, txnId: txn.id, amountCents: 8000);
  return (session, planId.id);
}

Future<(LedgerSession, String)> sessionWithLegacyLinkedExpense() async {
  final (session, clock) = await planningSession(
    now: DateTime(2026, 12, 16, 12),
  );
  await ClaimAccountUseCase(session: session)(
    name: '日常账户',
    type: AccountType.cash,
    openingBalanceCents: 100000,
  );
  final account = session.view.accounts.single;
  final planId = await PlanUseCase(session: session).create(
    PlanSpec(
      title: '搬家计划',
      startAt: DateTime(2026, 12, 1),
      endAt: DateTime(2026, 12, 31),
      targetCents: 10000,
      targetDirection: PlanTargetDirection.outflow,
    ),
  );
  final flowId = await PlanningUseCase(session: session).addFutureFlow(
    kind: PlanKind.expense,
    title: '搬家费',
    amountCents: 6000,
    expectedAt: DateTime(2026, 12, 10),
    planId: planId,
  );
  clock.value = DateTime(2026, 12, 9, 12, 1);
  await AddTxnUseCase(session: session)(
    accountHint: account.displayName,
    amountCents: 6000,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: clock.value,
    counterparty: '搬家公司',
    description: '搬家费',
  );
  final txn = session.view.txnsOf().single;
  await PlanningUseCase(session: session)
      .linkSettlement(futureFlowId: flowId, txnId: txn.id, amountCents: 6000);
  return (session, planId);
}

void main() {
  testWidgets('计划实际收支页显示已归属流水', (tester) async {
    final (session, planId) = await sessionWithLinkedExpense();

    await tester.pumpWidget(
      MaterialApp(
        home: PlanActualTransactionsPage(
          session: session,
          planId: planId,
          planTitle: '房租计划',
        ),
      ),
    );

    expect(find.text('实际收支'), findsOneWidget);
    expect(find.text('这个计划的流水'), findsOneWidget);
    expect(find.text('1 笔'), findsOneWidget);
    expect(find.text('房东'), findsOneWidget);
    expect(find.textContaining('12 月房租'), findsOneWidget);
    expect(find.text('-¥ 80.00'), findsWidgets);
  });

  testWidgets('统一计划详情有实际收支入口', (tester) async {
    final (session, planId) = await sessionWithLinkedExpense();

    await tester.pumpWidget(
      MaterialApp(
        home: PlanNodeDetailPage(session: session, nodeId: planId),
      ),
    );

    // 支出计划详情直接看关联流水：行样式与实际收支明细一致，入口是「查看更多」。
    expect(find.text('查看更多'), findsOneWidget);
    expect(find.text('实际收支明细'), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-node-linked-transactions')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('关联流水'), findsOneWidget);
    expect(find.textContaining('12 月房租'), findsWidgets);
    expect(find.textContaining('房东'), findsWidgets);
    expect(find.textContaining('-¥ 80.00'), findsWidgets);
    // 「查看更多」进完整实际收支明细页。
    await tester.ensureVisible(
      find.byKey(const ValueKey('plan-actual-transactions')),
    );
    await tester.pumpAndSettle();
    // 顶栏玻璃覆盖在内容上，往下挪一点再点。
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 160));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-actual-transactions')));
    await tester.pumpAndSettle();
    expect(find.text('这个计划的流水'), findsOneWidget);
  });

  testWidgets('统一计划详情的进度金额标签可点进对应流水', (tester) async {
    final (session, planId) = await sessionWithLinkedExpense();

    await tester.pumpWidget(
      MaterialApp(
        home: PlanNodeDetailPage(session: session, nodeId: planId),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.text('¥ 80.00 / ¥ 100.00');
    expect(label, findsOneWidget);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(find.text('这个计划的流水'), findsOneWidget);
    expect(find.textContaining('12 月房租'), findsWidgets);
  });

  testWidgets('攒钱计划攒一笔的调拨流水关联到攒钱计划并显示在关联流水里', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '随手攒',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    await PlanSavingUseCase(session: session)
        .deposit(goalId: goalId, amountCents: 20000);
    final transfer = session.view.txnsOf().singleWhere(
      (txn) => txn.flow == FlowKind.transfer,
    );

    // 计划流水查询与流水详情的计划归属都要认得这笔调拨流水。
    final actual = PlanActualTxnQuery(session: session)(goalId);
    expect(actual.map((txn) => txn.id), contains(transfer.id));
    final links = txnPlanLinks(session, transfer);
    expect(links, hasLength(1));
    expect(links.single.nodeId, goalId);
    expect(links.single.amountCents, 20000);

    await tester.pumpWidget(
      MaterialApp(
        home: PlanNodeDetailPage(session: session, nodeId: goalId),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('关联流水'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('plan-node-linked-transactions')),
      findsOneWidget,
    );
    expect(find.textContaining('200.00'), findsWidgets);
  });

  testWidgets('旧计划详情也有实际收支入口', (tester) async {
    final (session, planId) = await sessionWithLegacyLinkedExpense();

    await tester.pumpWidget(
      MaterialApp(
        home: PlanDetailPage(session: session, planId: planId),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('plan-actual-transactions')));
    await tester.pumpAndSettle();

    expect(find.text('搬家计划'), findsOneWidget);
    expect(find.text('搬家公司'), findsOneWidget);
    expect(find.text('-¥ 60.00'), findsWidgets);
  });
}
