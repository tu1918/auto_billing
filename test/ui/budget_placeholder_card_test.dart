// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/pages/budget_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('BP-06 周期支出占位算进预算卡的已承诺与扣除承诺后可用', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.budget),
    );
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        maxOccurrences: 2,
        placement: PlanRecurrencePlacement.onStartDay,
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 1, 15),
      ),
    );

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('已承诺'), findsOneWidget);
    expect(find.text('¥ 500.00'), findsWidgets);
    expect(find.text('扣除承诺后可用'), findsOneWidget);
    expect(find.text('¥ 2500.00'), findsWidgets);
    expect(session.budgetNow.envelopes.single.freeAfterCommittedCents, 250000);
  });
}
