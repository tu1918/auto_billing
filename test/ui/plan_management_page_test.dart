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
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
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

    // 周期计划只有一行，期数按规则本身（共 3 期），不按物化节点数。
    expect(find.text('工资'), findsOneWidget);
    expect(find.textContaining('共 3 期'), findsOneWidget);
    expect(find.text('年终奖'), findsOneWidget);
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('plan-node-${occurrence.nodeId}')),
        findsNothing,
      );
    }

    // 点右侧箭头展开才列出各期。
    await tester.tap(find.byKey(ValueKey('plan-rule-toggle-$ruleId')));
    await tester.pumpAndSettle();
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('plan-node-${occurrence.nodeId}')),
        findsOneWidget,
      );
    }

    // 再点一次收起。
    await tester.tap(find.byKey(ValueKey('plan-rule-toggle-$ruleId')));
    await tester.pumpAndSettle();
    for (final occurrence in occurrences) {
      expect(
        find.byKey(ValueKey('plan-node-${occurrence.nodeId}')),
        findsNothing,
      );
    }
  });

  testWidgets('点规则行打开规则编辑，保存只改未生成期次并保留期数上限', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2027, 1, 15, 12));
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '分期收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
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
    await pumpPlanManagement(tester, session);

    await tester.tap(find.byKey(ValueKey('plan-rule-$ruleId')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-page')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('recurring-rule-detail-edit')));
    await tester.pumpAndSettle();
    expect(find.text('编辑周期事件'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '2000',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await tester.pumpAndSettle();

    expect(session.planRecurrences.stoppedOn.containsKey(ruleId), isTrue);
    final active = session.planRecurrences.current.values
        .where(
          (rule) => !session.planRecurrences.stoppedOn.containsKey(rule.id),
        )
        .single;
    expect(active.amountCents, 200000);
    expect(active.anchorDate, DateTime(2027, 1, 16));
    // 上限 3 期，已过 1 期，新规则接着生成剩下的 2 期。
    expect(active.maxOccurrences, 2);
    expect(find.textContaining('共 2 期'), findsOneWidget);
  });

  testWidgets('长期周期规则只物化一年期次，规则行仍显示长期', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '工资收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 350000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 16),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 12, 16),
      ),
    );
    expect(session.planRecurrences.occurrencesOf(ruleId), hasLength(13));

    await pumpPlanManagement(tester, session);

    expect(find.text('工资收入'), findsOneWidget);
    expect(find.textContaining('长期'), findsOneWidget);
    expect(find.textContaining('13 期'), findsNothing);
  });
}
