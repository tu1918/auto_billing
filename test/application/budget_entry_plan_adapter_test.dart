import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/budget_entry_plan_adapter.dart';
import 'package:flowledger/ui/widgets/budget_entry_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

BudgetEntryInput _monthInput({
  int amountCents = 60000,
  BudgetScope scope = BudgetScope.total,
  String? categoryId,
  BudgetRolloverPolicy rollover = BudgetRolloverPolicy.none,
}) => BudgetEntryInput(
  direction: PlanDirection.outflow,
  period: BudgetPeriodUnit.month,
  scope: scope,
  allocatedCents: amountCents,
  categoryId: categoryId,
  rolloverPolicy: rollover,
);

void main() {
  test('旧预算入口只形成统一周期节点和独立语义', () async {
    final (session, _) = await planningSession();
    final categoryId = session.view.categories.nodes
        .firstWhere((node) => node.name == '餐饮')
        .id;

    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: _monthInput(scope: BudgetScope.category, categoryId: categoryId),
    );

    final node = session.planBudgetView.byId(nodeId)!;
    expect(node.parentId, isNull);
    expect(node.amountCents, 60000);
    expect(node.period.start, DateTime(2026, 11, 1));
    expect(node.period.end, DateTime(2026, 11, 30));
    expect(session.planSemantics.of(nodeId)?.categoryId, categoryId);
    expect(session.planRecurrences.current, hasLength(1));
    expect(session.evidence.decisions.whereType<BudgetPlanCreated>(), isEmpty);
    expect(session.view.txnsOf(), isEmpty);

    final view = session.budgetForRange(
      DateTime(2026, 11, 1),
      DateTime(2026, 12, 1),
    );
    expect(view.envelopes.single.planId, nodeId);
    expect(view.envelopes.single.allocatedCents, 60000);
    expect(view.envelopes.single.categoryId, categoryId);
  });

  test('真实入口的修订更新同一节点，不改变周期、标题和语义', () async {
    final (session, _) = await planningSession();
    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: _monthInput(),
    );
    final before = session.planBudgetView.byId(nodeId)!;

    await reviseUnifiedBudgetFromEntry(
      session: session,
      nodeId: nodeId,
      input: const BudgetReviseInput(
        allocatedCents: 80000,
        rolloverPolicy: BudgetRolloverPolicy.none,
      ),
    );

    final after = session.planBudgetView.byId(nodeId)!;
    expect(after.amountCents, 80000);
    expect(after.title, before.title);
    expect(after.period.start, before.period.start);
    expect(after.period.end, before.period.end);
    expect(session.planBudgetView.nodes, hasLength(1));
    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeRevised>(),
      hasLength(1),
    );
  });

  test('结转和目标日均作为同一节点的策略保留', () async {
    final (session, _) = await planningSession();
    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: _monthInput(rollover: BudgetRolloverPolicy.carryBalance),
    );
    expect(
      session.planSemantics.of(nodeId)?.rolloverPolicy,
      BudgetRolloverPolicy.carryBalance,
    );
    expect(session.planBudgetView.nodes, hasLength(1));
  });

  test('修订预算改到周期规则上：这期及以后一起改', () async {
    final (session, _) = await planningSession();
    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: _monthInput(),
    );
    final rule = session.planRecurrences.current.values.single;
    final recurrence = PlanRecurrenceUseCase(session: session);
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: rule.id,
        throughDay: DateTime(2026, 12, 1),
      ),
    );
    final occurrences = session.planRecurrences.occurrencesOf(rule.id);
    expect(occurrences, hasLength(2));
    final nextNodeId = occurrences.last.nodeId;

    await reviseUnifiedBudgetFromEntry(
      session: session,
      nodeId: nodeId,
      input: const BudgetReviseInput(
        allocatedCents: 80000,
        rolloverPolicy: BudgetRolloverPolicy.carryBalance,
      ),
    );

    // 这一期、规则模板、已经物化的下一期一起改。
    expect(session.planBudgetView.byId(nodeId)!.amountCents, 80000);
    expect(session.planRecurrences.byId(rule.id)!.amountCents, 80000);
    expect(session.planBudgetView.byId(nextNodeId)!.amountCents, 80000);
    expect(
      session.planSemantics.of(nextNodeId)?.rolloverPolicy,
      BudgetRolloverPolicy.carryBalance,
    );
    // 之后才物化的期次也按新规则。
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: rule.id,
        throughDay: DateTime(2027, 1, 1),
      ),
    );
    final later = session.planRecurrences.occurrencesOf(rule.id).last;
    expect(later.period.start, DateTime(2027, 1, 1));
    expect(session.planBudgetView.byId(later.nodeId)!.amountCents, 80000);
  });

  test('修订预算不只改当期节点：规则没有变的话下一期就不会跟着改', () async {
    final (session, _) = await planningSession();
    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: _monthInput(),
    );
    final rule = session.planRecurrences.current.values.single;
    final recurrence = PlanRecurrenceUseCase(session: session);
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: rule.id,
        throughDay: DateTime(2026, 12, 1),
      ),
    );
    final nextNodeId = session.planRecurrences.occurrencesOf(rule.id).last.nodeId;

    await reviseUnifiedBudgetFromEntry(
      session: session,
      nodeId: nodeId,
      input: const BudgetReviseInput(
        allocatedCents: 80000,
        rolloverPolicy: BudgetRolloverPolicy.none,
      ),
    );

    expect(session.planBudgetView.byId(nextNodeId)!.amountCents, 80000);
    expect(session.planBudgetView.byId(nodeId)!.amountCents, 80000);
  });

}
