import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/ui/pages/plan_funding_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  testWidgets('资金页创建需求并从账户余额预留', (tester) async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '本月支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 11, 22),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: PlanFundingPage(session: session)),
    );

    await tester.tap(find.text('资金需求'));
    await tester.pumpAndSettle();
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogFields, '300');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(session.planFunding.needs, hasLength(1));
    final need = session.planFunding.needs.single;
    expect(need.amountCents, 30000);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预留账户余额'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(session.planFunding.progressOf(need.id).reservedCents, 30000);
    expect(session.view.balancesCents.values.single, 100000);
  });
}
