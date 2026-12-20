// test/application/plan_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/plan_lifecycle.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_view.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('PLU-01 创建规划与初始外部留存原子写入，不动账户余额与流水', () async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 1000000,
      initialSavedNote: '现有存款划拨',
    );
    expect(session.view.txnsOf(), isEmpty);
    expect(session.view.balancesCents, isEmpty);
    final summary = session.planView.summaryById(id)!;
    expect(summary.funding!.savedCents, 1000000);
    expect(summary.funding!.monthlyContributionCents, 400000);
  });

  test('PLU-02 逻辑留存不能调成负数，已结束规划不能修订或移入', () async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '储备',
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 200000,
    );
    await expectLater(
      plans.adjustSaved(planId: id, deltaCents: -250000),
      throwsArgumentError,
    );
    await plans.adjustSaved(planId: id, deltaCents: -50000);
    expect(session.planning.savedByPlan[id], 150000);

    await plans.close(id);
    await expectLater(
      plans.revise(id, PlanSpec(title: '改名')),
      throwsArgumentError,
    );
    await expectLater(
      PlanningUseCase(session: session).addFutureFlow(
        kind: PlanKind.expense,
        title: 'x',
        amountCents: 100,
        expectedAt: DateTime(2026, 12, 1),
        planId: id,
      ),
      throwsArgumentError,
    );
  });

  test('PLU-03 S6 结束有未结成员的规划：直接结束被拒；移出和取消各自生效，规则不停用', () async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final planning = PlanningUseCase(session: session);
    final p1 = await plans.create(
      PlanSpec(
        title: '旅行 A',
        startAt: DateTime(2027, 1, 1),
        endAt: DateTime(2027, 1, 5),
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
      initialSavedCents: 500000,
    );
    final f1 = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 300000,
      expectedAt: DateTime(2027, 1, 1),
      planId: p1,
    );
    final r1 = await planning.createRecurring(
      kind: PlanKind.expense,
      title: '保费',
      amountCents: 50000,
      firstDueAt: DateTime(2026, 12, 1),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      planId: p1,
    );

    // 直接结束被拒。
    await expectLater(plans.close(p1), throwsArgumentError);

    // 移出并结束：成员回到未归组、状态不变，规则照常运行，不再占用留存。
    await plans.close(p1, mode: PlanCloseMode.moveOpenMembers);
    expect(session.planning.planById(p1)!.closed, isTrue);
    expect(session.planning.fundingOf(p1), isNull);
    final flowAfter = session.planning.flows.firstWhere((f) => f.spec.id == f1);
    expect(flowAfter.planId, isNull);
    expect(flowAfter.state, FutureFlowState.planned);
    expect(session.planning.ruleById(r1)!.planId, isNull);
    expect(session.planning.ruleById(r1)!.stoppedFrom, isNull);

    // 取消并结束：一次性收支取消，规则仍移出不停用。
    final p2 = await plans.create(PlanSpec(title: '旅行 B'));
    final f2 = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '酒店',
      amountCents: 200000,
      expectedAt: DateTime(2027, 2, 1),
      planId: p2,
    );
    await plans.moveRecurringRule(r1, planId: p2);
    await plans.close(p2, mode: PlanCloseMode.cancelOpenFlows);
    final f2After = session.planning.flows.firstWhere((f) => f.spec.id == f2);
    expect(f2After.state, FutureFlowState.cancelled);
    expect(session.planning.ruleById(r1)!.planId, isNull);
    expect(session.planning.ruleById(r1)!.stoppedFrom, isNull);
  });

  test('PLU-04 联合规划列表平级包含日常预算与专项目标，旧库无规划 op 时只含预算', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 800000,
      anchorDate: DateTime(2026, 11, 1),
    );
    expect(session.planView.summaries, isEmpty);
    expect(session.unifiedPlans, hasLength(1));
    expect(session.unifiedPlans.single, isA<RoutineBudgetPlanItem>());

    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    expect(session.unifiedPlans, hasLength(2));
    expect(session.unifiedPlans[0], isA<RoutineBudgetPlanItem>());
    expect(session.unifiedPlans[1], isA<SpecialPlanItem>());
  });

  test('PLU-07 暂停只停留存与让出，启动后恢复；已结束不能暂停', () async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final lifecycle = PlanLifecycleUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '储备',
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 200000,
    );
    expect(session.planning.fundingOf(id), isNotNull);

    await lifecycle.pause(id);
    expect(session.planView.summaryById(id)!.phase, PlanPhase.paused);
    expect(session.planView.summaryById(id)!.plan.paused, isTrue);
    expect(session.planning.fundingOf(id), isNull);

    await lifecycle.resume(id);
    expect(session.planView.summaryById(id)!.plan.paused, isFalse);
    expect(session.planning.fundingOf(id), isNotNull);

    await plans.close(id);
    await expectLater(lifecycle.pause(id), throwsArgumentError);
    await expectLater(lifecycle.resume(id), throwsArgumentError);
  });

  test('PLU-08 删除计划后列表里不再有它，成员回到未归组，真实流水不动', () async {
    final (session, _) = await planningSessionWithExpense(120000);
    final plans = PlanUseCase(session: session);
    final lifecycle = PlanLifecycleUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '换季',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2026, 12, 31),
        targetCents: 100000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
    );
    final flowId = await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '外套',
      amountCents: 60000,
      expectedAt: DateTime(2026, 12, 20),
      planId: id,
    );
    final before = session.view.txnsOf().length;

    await lifecycle.delete(id);

    expect(session.planView.summaryById(id), isNull);
    expect(session.planView.summaries.map((item) => item.plan.id), isNot(contains(id)));
    expect(
      session.planning.flows.firstWhere((flow) => flow.spec.id == flowId).planId,
      isNull,
    );
    expect(session.view.txnsOf().length, before);
  });
}
