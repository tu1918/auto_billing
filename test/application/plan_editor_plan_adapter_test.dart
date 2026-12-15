import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('专项目标和成员写入统一树，旧只读视图从同一状态合成', () async {
    final (session, _) = await planningSession();
    final spec = PlanSpec(
      title: '日本旅行',
      startAt: DateTime(2026, 12, 1),
      endAt: DateTime(2026, 12, 31),
      targetCents: 100000,
      targetDirection: PlanTargetDirection.outflow,
    );
    final rootId = await createUnifiedGoalFromEditor(
      session: session,
      spec: spec,
      initialSavedCents: 10000,
      items: [
        PlanGoalItemInput(
          title: '机票',
          amountCents: 30000,
          date: DateTime(2026, 12, 10),
        ),
        PlanGoalItemInput(
          title: '酒店',
          amountCents: 40000,
          date: DateTime(2026, 12, 12),
        ),
      ],
    );

    final root = session.planBudgetView.byId(rootId)!;
    expect(root.amountCents, 100000);
    expect(session.planBudgetView.ownAmountAt(rootId), 30000);
    expect(session.planBudgetView.allocatedByParent(rootId), 70000);
    expect(session.planSemantics.of(rootId)?.usage, PlanUsage.goal);
    expect(session.planSemantics.of(rootId)?.initialSavedCents, 10000);
    expect(session.evidence.decisions.whereType<PlanCreated>(), isEmpty);
    expect(session.evidence.decisions.whereType<FutureFlowAdded>(), isEmpty);

    final summary = session.planView.summaries.single;
    expect(summary.plan.id, rootId);
    expect(summary.plan.spec.title, '日本旅行');
    expect(summary.totalOutCents, 70000);
    expect(session.planning.flows.map((flow) => flow.spec.title).toSet(), {
      '机票',
      '酒店',
    });
    expect(session.planning.fundings.single.planId, rootId);
    expect(session.planning.fundings.single.savedCents, 10000);
  });
}
