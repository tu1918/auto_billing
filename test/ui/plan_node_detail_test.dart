// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/draft.dart';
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
}
