import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan_migration.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/application/queries/planned_activity_query.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_migration.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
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

  test('旧周期规则连同历史期次、结算与跳过一起转换，转换后不再重复旧期次', () async {
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    final ruleId = await planning.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1500000,
      firstDueAt: DateTime(2026, 9, 10, 9),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 1500000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 10, 10, 10),
      description: '工资到账',
    );
    final txnId = session.view.txnsOf().single.id;
    final legacy = session.legacyPlanning.flows
        .where((flow) => flow.spec.sourceRuleId == ruleId)
        .toList();
    final october = legacy.firstWhere(
      (flow) => flow.spec.expectedAt!.month == 10,
    );
    final november = legacy.firstWhere(
      (flow) => flow.spec.expectedAt!.month == 11,
    );
    await planning.linkSettlement(
      futureFlowId: october.spec.id,
      txnId: txnId,
      amountCents: 1500000,
    );
    await planning.skipFutureFlow(november.spec.id);

    final summary = await PlanMigrationUseCase(session: session).migrate();
    expect(summary.migratedRules, 1);
    expect(summary.pendingRules, 0);

    final link = session.planMigration.linkOf(
      LegacyPlanSourceKind.recurringRule,
      ruleId,
    )!;
    expect(link.isResolved, isTrue);
    final occurrences = session.planRecurrences.occurrencesOf(link.targetId!);
    expect(occurrences.map((value) => value.period.start), [
      DateTime(2026, 9, 10),
      DateTime(2026, 10, 10),
      DateTime(2026, 11, 10),
    ]);

    final octoberNode = occurrences[1].nodeId;
    final novemberNode = occurrences[2].nodeId;
    expect(session.planFunding.actualReceivedByNode(octoberNode), 1500000);
    expect(
      session.planFunding.settlements.single.ledgerTxnId,
      txnId,
    );
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds,
      contains(novemberNode),
    );
    // 旧期次不再出现在兼容视图里，否则同一笔钱会出两条。
    expect(
      session.planning.flows.where(
        (flow) => flow.spec.sourceRuleId == ruleId,
      ),
      isEmpty,
    );
    expect(
      session.planning.flows.where((flow) => flow.spec.id == octoberNode),
      hasLength(1),
    );

    final again = await PlanMigrationUseCase(session: session).migrate();
    expect(again.migratedRules, 0);
    expect(again.pendingRules, 0);
  });

  test('无法转换的旧记录留在原地，手动丢弃后不再被任何视图读取', () async {
    final (session, _) = await planningSession();
    final planning = PlanningUseCase(session: session);
    final flowId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '浮动时间',
      amountCents: 5000,
      expectedAt: DateTime(2026, 12, 10),
      windowDays: 2,
    );

    final migration = PlanMigrationUseCase(session: session);
    final summary = await migration.migrate();
    expect(summary.pendingFlows, 1);
    expect(session.planMigration.pending, hasLength(1));
    expect(
      session.planning.flows.where((flow) => flow.spec.id == flowId),
      hasLength(1),
    );

    expect(await migration.discardPending(), 1);
    expect(session.planMigration.pending, isEmpty);
    expect(
      session.planning.flows.where((flow) => flow.spec.id == flowId),
      isEmpty,
    );
    expect(
      session
          .planMigration
          .linkOf(LegacyPlanSourceKind.futureFlow, flowId)!
          .discarded,
      isTrue,
    );
    // 重跑迁移与再次丢弃都不会复活或重复处理。
    expect((await migration.migrate()).pendingFlows, 0);
    expect(await migration.discardPending(), 0);
    expect(
      session.planning.flows.where((flow) => flow.spec.id == flowId),
      isEmpty,
    );
  });

  test('资金转移的旧周期规则属于账户层事实，只进待处理', () async {
    final (session, _) = await planningSession();
    await session.run((tx) async {
      for (final (id, name) in [('acct:零钱', '零钱'), ('acct:理财', '理财')]) {
        tx.append(
          (opId, now) => AccountClaimed(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            accountId: id,
            name: name,
            type: AccountType.cash,
            openingBalanceCents: 0,
          ),
        );
      }
    });
    final ruleId = await PlanningUseCase(session: session).createRecurring(
      kind: PlanKind.transfer,
      title: '每月转理财',
      amountCents: 100000,
      firstDueAt: DateTime(2026, 12, 1, 9),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      fromAccountId: 'acct:零钱',
      toAccountId: 'acct:理财',
    );

    final summary = await PlanMigrationUseCase(session: session).migrate();
    expect(summary.migratedRules, 0);
    expect(summary.pendingRules, 1);
    final link = session.planMigration.linkOf(
      LegacyPlanSourceKind.recurringRule,
      ruleId,
    )!;
    expect(link.isResolved, isFalse);
    expect(link.pendingReason, contains('账户层'));
  });

  test('旧预算带已删除的收入联动开关时照常迁移，只丢提示、额度不动', () async {
    final (session, _) = await planningSession();
    // 旧账本里可能留着 incomeLinked: true；按旧 JSON 反序列化，模拟升级后的读取。
    final legacyVersion = BudgetPlanVersion.fromJson(const {
      'effectiveFrom': '2026-11-01T00:00:00.000',
      'direction': 'outflow',
      'scope': 'total',
      'allocatedCents': 300000,
      'incomeLinked': true,
    });
    await session.run((tx) async {
      tx.append(
        (opId, now) => BudgetPlanCreated(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: 'legacy-linked',
          period: BudgetPeriodUnit.month,
          anchorDate: DateTime(2026, 11, 1),
          version: legacyVersion,
        ),
      );
    });
    expect(session.legacyBudgetNow.envelopes, hasLength(1));

    final summary = await PlanMigrationUseCase(session: session).migrate();
    expect(summary.migratedBudgets, 1);
    final link = session.planMigration.linkOf(
      LegacyPlanSourceKind.budget,
      'legacy-linked',
    )!;
    expect(link.isResolved, isTrue);
    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.allocatedCents, 300000);
    expect(envelope.planId, isNot('legacy-linked'));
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

  test('启动迁移封存历史待收待还伴生节点，且可以重复执行', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final day = DateTime(2026, 12, 16);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '待收 · minimax',
        direction: PlanBudgetDirection.inflow,
        amountCents: 4800,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 4800)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        counterpartyId: null,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.due,
        sourceTxnId: 'txn:raw:legacy:0',
      ),
    );

    final first = await PlanMigrationUseCase(session: session).migrate();
    expect(first.retiredDueCompanions, 1);
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds,
      contains(ref.id),
    );

    final second = await PlanMigrationUseCase(session: session).migrate();
    expect(second.retiredDueCompanions, 0);
  });
}
