// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/plan_node_detail_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('统一节点详情可以记一笔结算、修改名称金额并封存', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '兼职结算',
        direction: PlanBudgetDirection.inflow,
        amountCents: 320000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 320000)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.activity,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('兼职结算'), findsWidgets);
    expect(find.textContaining('还差'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-node-settle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-settle-confirm')));
    await tester.pumpAndSettle();
    expect(session.planFunding.actualReceivedByNode(ref.id), 320000);

    await tester.tap(find.byKey(const ValueKey('plan-node-revise')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-revise-title')),
      '年终奖',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-revise-amount')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-revise-confirm')));
    await tester.pumpAndSettle();
    final node = session.planBudgetView.byId(ref.id)!;
    expect(node.title, '年终奖');
    expect(node.amountCents, 500000);

    await tester.tap(find.byKey(const ValueKey('plan-node-seal')));
    await tester.pumpAndSettle();
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds,
      contains(ref.id),
    );
    expect(find.byKey(const ValueKey('plan-node-settle')), findsNothing);
  });

  testWidgets('统一节点详情可以关联已有流水，只占用其中一部分金额', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 12),
      counterparty: '便利店',
      description: '午饭',
    );
    final txn = session.view.txns.single;
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 50000)],
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final balanceBefore = session.view.balancesCents[accountId];
    final txnCountBefore = session.view.txns.length;

    await tester.tap(find.byKey(const ValueKey('plan-node-link')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('plan-node-link-txn:${txn.id}')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-link-amount')),
      '120',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-link-confirm')));
    await tester.pumpAndSettle();

    expect(session.planFunding.actualPaidByNode(ref.id), 12000);
    expect(session.planFunding.settlements.single.ledgerTxnId, txn.id);
    // 关联不重复记账：不写新流水，也不改变余额。
    expect(session.view.txns, hasLength(txnCountBefore));
    expect(session.view.balancesCents[accountId], balanceBefore);
  });
}
