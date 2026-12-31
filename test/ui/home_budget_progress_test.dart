import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/budget_entry_plan_adapter.dart';
import 'package:flowledger/ui/home_budget_progress.dart';
import 'package:flowledger/ui/widgets/budget_entry_dialog.dart';

import '../support/planning_test_support.dart';

BudgetEntryInput _monthInput() => const BudgetEntryInput(
  direction: PlanDirection.outflow,
  period: BudgetPeriodUnit.month,
  scope: BudgetScope.total,
  allocatedCents: 60000,
);

void main() {
  test('预算规则生成的期次用规则 id 作首页预算进度的稳定引用', () async {
    final (session, clock) = await planningSession(now: DateTime(2026, 11, 20));
    final firstNodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: _monthInput(),
    );

    final options = homeBudgetProgressOptions(session);
    expect(options, hasLength(1));
    final ref = options.single.ref;
    expect(ref, startsWith('rule:'));
    expect(
      homeBudgetProgressEnvelope(session, session.budgetNow, ref)?.planId,
      firstNodeId,
    );

    // 下个月的新期次换了节点 id，同一个规则引用仍然能匹配到它。
    clock.value = DateTime(2026, 12, 20);
    final rule = session.planRecurrences.current.values.single;
    await PlanRecurrenceUseCase(session: session).materialize(
      MaterializePlanRecurrence(
        ruleId: rule.id,
        throughDay: DateTime(2026, 12, 20),
      ),
    );
    final envelope = homeBudgetProgressEnvelope(
      session,
      session.budgetNow,
      ref,
    );
    expect(envelope, isNotNull);
    expect(envelope!.planId, isNot(firstNodeId));
  });
}
