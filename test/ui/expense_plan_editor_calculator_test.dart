// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/pages/expense_plan_editor_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('EC-01 支出计划编辑器可调起计算器并一键回填额度', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await ClaimAccountUseCase(session: session).call(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ExpensePlanEditorPage(
          session: session,
          initialPeriod: ReportPeriod.covering(
            DateTime(2026, 12, 1),
            ReportPeriodUnit.month,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('expense-plan-calculator')));
    await tester.pumpAndSettle();
    // 没有支出承诺时，最多可支出 = 现金池 5000。
    expect(find.byKey(const ValueKey('calculator-limit')), findsOneWidget);
    expect(find.byKey(const ValueKey('calculator-apply')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('calculator-apply')));
    await tester.pumpAndSettle();

    final amountField = tester.widget<TextField>(
      find.byKey(const ValueKey('expense-plan-amount')),
    );
    expect(amountField.controller?.text, '5000.00');
    // 只是回填表单，没有保存任何计划。
    expect(session.planBudgetView.nodes, isEmpty);
  });
}