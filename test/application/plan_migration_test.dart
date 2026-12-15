import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan_migration.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/application/queries/planned_activity_query.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_migration.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('可确定的旧目标和未来收支幂等转换，模糊期间进入待处理', () async {
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2026, 12, 31),
        targetCents: 100000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    final planning = PlanningUseCase(session: session);
    final flowId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '车票',
      amountCents: 20000,
      expectedAt: DateTime(2026, 12, 10),
      commitment: CommitmentKind.committed,
    );
    final pendingId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '浮动时间',
      amountCents: 5000,
      expectedAt: DateTime(2026, 12, 10),
      windowDays: 2,
    );

    final migration = PlanMigrationUseCase(session: session);
    final first = await migration.migrate();
    expect(first.migratedPlans, 1);
    expect(first.migratedFlows, 1);
    expect(first.pendingFlows, 1);

    final planLink = session.planMigration.linkOf(
      LegacyPlanSourceKind.plan,
      planId,
    )!;
    final flowLink = session.planMigration.linkOf(
      LegacyPlanSourceKind.futureFlow,
      flowId,
    )!;
    expect(planLink.isResolved, isTrue);
    expect(flowLink.isResolved, isTrue);
    expect(
      session.planBudgetView.byId(planLink.targetId!)?.amountCents,
      100000,
    );
    expect(
      session.planView.summaries.map((value) => value.plan.id),
      isNot(contains(planId)),
    );
    expect(
      session
          .budgetForRange(DateTime(2026, 12, 1), DateTime(2027, 1, 1))
          .envelopes
          .map((value) => value.planId),
      contains(planLink.targetId),
    );
    expect(
      session.planBudgetView.byId(flowLink.targetId!)?.projection,
      isA<PlanBudgetByDayProjection>(),
    );
    expect(
      session.planMigration
          .linkOf(LegacyPlanSourceKind.futureFlow, pendingId)
          ?.pendingReason,
      contains('唯一到期日'),
    );
    final activity = PlannedActivityQuery(session: session)
        .inRange(DateTime(2026, 12, 10), DateTime(2026, 12, 10));
    final migratedFlow = activity.items.singleWhere(
      (item) => item.nodeId == flowLink.targetId,
    );
    expect(migratedFlow.legacySourceId, flowId);
    expect(migratedFlow.plannedCents, 20000);
    expect(activity.pendingLegacy.map((item) => item.sourceId), [pendingId]);

    final second = await migration.migrate();
    expect(second.migratedPlans, 0);
    expect(second.migratedFlows, 0);
    expect(session.planBudgetView.nodes, hasLength(2));
    final linkEvent = session.evidence.decisions
        .whereType<PlanMigrationLinkRecorded>()
        .first;
    expect(Op.fromJson(linkEvent.toJson()).toJson(), linkEvent.toJson());
  });

  test('旧周期预算迁成规则后兼容读取只显示统一节点，不再重复旧卡片', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 60000,
      anchorDate: DateTime(2026, 11, 1),
      dailyPaceCents: 2000,
      rolloverPolicy: BudgetRolloverPolicy.carryBalance,
    );
    expect(session.legacyBudgetNow.envelopes, hasLength(1));
    expect(session.budgetNow.envelopes, hasLength(1));

    final summary = await PlanMigrationUseCase(session: session).migrate();
    expect(summary.migratedBudgets, 1);
    final sourceId = session.legacyBudgetNow.envelopes.single.planId;
    final link = session.planMigration.linkOf(
      LegacyPlanSourceKind.budget,
      sourceId,
    )!;
    expect(link.isResolved, isTrue);
    expect(session.planRecurrences.current, contains(link.targetId));
    expect(session.budgetNow.envelopes, hasLength(1));
    expect(session.budgetNow.envelopes.single.planId, isNot(sourceId));
    expect(session.budgetNow.envelopes.single.dailyPaceCents, 2000);
    expect(
      session.budgetNow.envelopes.single.rolloverPolicy,
      BudgetRolloverPolicy.carryBalance,
    );
  });
}
