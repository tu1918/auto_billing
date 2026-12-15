import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/ui/adapters/planning_entry_plan_adapter.dart';
import 'package:flowledger/ui/widgets/planning_entry_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanningEntryInput _input({
  bool repeat = false,
  PlanKind kind = PlanKind.expense,
  int windowDays = 0,
}) => PlanningEntryInput(
  kind: kind,
  title: kind == PlanKind.income ? '工资' : '聚餐',
  amountCents: 30000,
  firstDueAt: DateTime(2026, 12, 10),
  repeat: repeat,
  recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
  endDate: repeat ? DateTime(2027, 3, 10) : null,
  windowDays: windowDays,
  committed: true,
);

void main() {
  test('一次性收支复用统一节点并能从兼容规划列表读取', () async {
    final (session, _) = await planningSession();
    final id = await createUnifiedActivityFromPlanningEntry(
      session: session,
      input: _input(windowDays: 2),
    );

    final nodeId = id!;
    final node = session.planBudgetView.byId(nodeId)!;
    expect(node.period.start, DateTime(2026, 12, 10));
    expect(node.period.end, DateTime(2026, 12, 12));
    expect(node.projection, isA<PlanBudgetStraightLineProjection>());
    expect(session.planSemantics.of(nodeId)?.usage, PlanUsage.activity);
    expect(
      session.planSemantics.of(nodeId)?.timingCertainty,
      TimingCertainty.likely,
    );
    final compatible = session.planning.flows.single;
    expect(compatible.spec.id, nodeId);
    expect(compatible.spec.expectedWindow?.width.inDays, 2);
    expect(session.evidence.decisions.whereType<FutureFlowAdded>(), isEmpty);
    expect(session.view.txns, isEmpty);
  });

  test('周期收支形成明确期次而不是无限节点', () async {
    final (session, _) = await planningSession();
    final id = await createUnifiedActivityFromPlanningEntry(
      session: session,
      input: _input(repeat: true),
    );
    expect(id, isNotNull);
    final occurrence = session.planRecurrences.occurrencesOf(
      session.planRecurrences.current.keys.single,
    );
    expect(occurrence, hasLength(1));
    expect(occurrence.single.nodeId, id);
    expect(session.planSemantics.of(id!)?.usage, PlanUsage.activity);
  });

  test('转账和往来归还仍交回账户与往来域', () async {
    final (session, _) = await planningSession();
    final before = session.evidence.decisions.length;
    final id = await createUnifiedActivityFromPlanningEntry(
      session: session,
      input: _input(kind: PlanKind.transfer),
    );
    expect(id, isNull);
    expect(session.evidence.decisions, hasLength(before));
    expect(session.planBudgetView.nodes, isEmpty);
  });
}
