import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('分配页用「上个月支出比收入多」的说法提示差额，可选分期生成存回目标', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '日常账户',
      amountCents: 900000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10, 12),
    );

    usePhoneHeight(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanRulesView(
            session: session,
            category: PlanRuleCategory.allocation,
            bottomInset: 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('上个月支出比收入多了 ¥ 9000.00'), findsOneWidget);
    expect(find.textContaining('支出 ¥ 9000.00，收入 ¥ 0.00'), findsOneWidget);
    expect(find.textContaining('9000.00'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('pool-deficit-installment')));
    await tester.pumpAndSettle();

    final goals = session.planBudgetView.nodes
        .where(
          (node) => session.planSemantics.of(node.id)?.usage == PlanUsage.goal,
        )
        .toList();
    expect(goals, hasLength(1));
    expect(goals.single.title, '存回上月超支 · 2026-11');
    expect(goals.single.amountCents, 900000);
    expect(session.planSemantics.of(goals.single.id)?.periodicSaveCents, 300000);
  });

  testWidgets('一次性存回后生成「存回上月超支」目标，旧资金池说法不再出现', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '日常账户',
      amountCents: 900000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10, 12),
    );

    usePhoneHeight(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanRulesView(
            session: session,
            category: PlanRuleCategory.allocation,
            bottomInset: 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('上个月支出比收入多了 ¥ 9000.00'), findsOneWidget);
    expect(find.textContaining('资金池'), findsNothing);

    await tester.tap(find.text('这个月一次性存回'));
    await tester.pumpAndSettle();

    final goal = session.planBudgetView.nodes
        .where(
          (node) => session.planSemantics.of(node.id)?.usage == PlanUsage.goal,
        )
        .single;
    expect(goal.title, '存回上月超支 · 2026-11');
    expect(goal.amountCents, 900000);
    expect(find.text('已创建存回目标'), findsOneWidget);
  });
}
