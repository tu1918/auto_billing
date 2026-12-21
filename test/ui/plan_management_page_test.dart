// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/pages/plan_management_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> pumpPlanManagement(
  WidgetTester tester,
  LedgerSession session,
) async {
  usePhoneHeight(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: PlanManagementView(session: session)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('计划管理把周期期次收成一行，点开才列出各期', (tester) async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 16, 12),
    );
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '工资',
        direction: PlanBudgetDirection.inflow,
        amountCents: 1099200,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 16),
        maxOccurrences: 3,
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 3, 1),
      ),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(3));
    await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '年终奖',
        direction: PlanBudgetDirection.inflow,
        amountCents: 500000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 16),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    await pumpPlanManagement(tester, session);

    // 周期计划只有一行，未展开时不列出任何一期。
    expect(find.text('工资'), findsOneWidget);
    expect(find.textContaining('3 期'), findsOneWidget);
    expect(find.text('年终奖'), findsOneWidget);
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('plan-node-${occurrence.nodeId}')),
        findsNothing,
      );
    }

    // 点开规则行才列出各期。
    await tester.tap(find.byKey(ValueKey('plan-rule-$ruleId')));
    await tester.pumpAndSettle();
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('plan-node-${occurrence.nodeId}')),
        findsOneWidget,
      );
    }

    // 再点一次收起。
    await tester.tap(find.byKey(ValueKey('plan-rule-$ruleId')));
    await tester.pumpAndSettle();
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('plan-node-${occurrence.nodeId}')),
        findsNothing,
      );
    }
  });
}
