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
  testWidgets('分配页在上一周期超额消耗资金池时提示补回，可选分期生成补回目标', (tester) async {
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

    expect(find.text('上期超额消耗了资金池'), findsOneWidget);
    expect(find.textContaining('9000.00'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('pool-deficit-installment')));
    await tester.pumpAndSettle();

    final goals = session.planBudgetView.nodes
        .where(
          (node) => session.planSemantics.of(node.id)?.usage == PlanUsage.goal,
        )
        .toList();
    expect(goals, hasLength(1));
    expect(goals.single.title, contains('补回资金池'));
    expect(goals.single.amountCents, 900000);
    expect(session.planSemantics.of(goals.single.id)?.periodicSaveCents, 300000);
  });
}
