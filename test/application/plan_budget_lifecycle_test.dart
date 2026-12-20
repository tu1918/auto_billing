import 'dart:convert';

import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/plan_budget_history.dart';
import 'package:flowledger/domain/plan_budget_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod _days(int start, int end) => PlanBudgetPeriod(
  start: DateTime(2026, 12, start),
  end: DateTime(2026, 12, end),
);

PlanBudgetPeriod _day(int day) => _days(day, day);

Op _roundTrip(Op op) =>
    Op.fromJson(jsonDecode(jsonEncode(op.toJson())) as Map<String, Object?>);

void main() {
  test('明确区分自己负责、直接分配和未分配，旧节点保持旧解释', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 2000,
        period: _day(15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 3000,
        period: _day(15),
      ),
    );
    await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '交通',
        direction: PlanBudgetDirection.outflow,
        amountCents: 1000,
        period: _day(15),
      ),
    );

    final tree = session.planBudgetView;
    expect(tree.ownAmountAt(parent.id), 2000);
    expect(tree.allocatedByParent(parent.id), 4000);
    expect(tree.availableAt(parent.id), 4000);
    expect(diagnosePlanBudget(tree), isEmpty);

    final json = tree.byId(parent.id)!.toJson()..remove('ownAmountCents');
    final legacy = PlanBudgetNode.fromJson(json);
    final legacyTree = PlanBudgetView(
      nodes: [
        legacy,
        ...tree.nodes.where((node) => node.parentId == parent.id),
      ],
    );
    expect(legacyTree.ownAmountAt(parent.id), 0);
    expect(legacyTree.availableAt(parent.id), 6000);
  });

  test('修订总额保留已有承诺，新增部分进入未分配', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 2000,
        period: _day(15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _day(15),
      ),
    );

    await usecase.revise(
      RevisePlanBudget(
        nodeId: parent.id,
        title: '十二月生活费',
        amountCents: 13000,
        period: _days(1, 31),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    final revised = session.planBudgetView.byId(parent.id)!;
    expect(revised.title, '十二月生活费');
    expect(revised.ownAmountCents, 2000);
    expect(session.planBudgetView.availableAt(parent.id), 6000);
    expect(session.planBudgetView.ownAmountAt(child.id), 5000);
    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeRevised>(),
      hasLength(1),
    );
    final revision = session.evidence.decisions
        .whereType<PlanBudgetNodeRevised>()
        .single;
    expect(_roundTrip(revision).toJson(), revision.toJson());
    expect(session.planBudgetHistory(parent.id).map((entry) => entry.action), [
      PlanBudgetHistoryAction.created,
      PlanBudgetHistoryAction.revised,
    ]);

    await expectLater(
      usecase.revise(
        RevisePlanBudget(
          nodeId: parent.id,
          title: revised.title,
          amountCents: 6999,
          period: revised.period,
          projection: revised.projection,
        ),
      ),
      throwsArgumentError,
    );
    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeRevised>(),
      hasLength(1),
    );
  });

  test('父期间必须继续容纳子项，自己负责额度只能从可用部分增减', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 2000,
        period: _days(1, 31),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '月底聚餐',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _day(25),
      ),
    );

    await expectLater(
      usecase.revise(
        RevisePlanBudget(
          nodeId: parent.id,
          title: '生活费',
          amountCents: 10000,
          period: _days(1, 20),
          projection: const PlanBudgetStraightLineProjection(),
        ),
      ),
      throwsArgumentError,
    );

    await usecase.setOwnShare(
      SetPlanBudgetOwnShare(nodeId: parent.id, ownAmountCents: 5000),
    );
    expect(session.planBudgetView.ownAmountAt(parent.id), 5000);
    expect(session.planBudgetView.availableAt(parent.id), 3000);
    final ownChange = session.evidence.decisions
        .whereType<PlanBudgetOwnShareChanged>()
        .single;
    expect(_roundTrip(ownChange).toJson(), ownChange.toJson());

    await expectLater(
      usecase.setOwnShare(
        SetPlanBudgetOwnShare(nodeId: parent.id, ownAmountCents: 8001),
      ),
      throwsArgumentError,
    );
    expect(session.planBudgetView.ownAmountAt(parent.id), 5000);
  });

  test('收回、追加和兄弟转移都只产生一个分配事件', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 2000,
        period: _day(15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final food = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 3000,
        period: _day(15),
      ),
    );
    final travel = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '出行',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _day(15),
      ),
    );

    await expectLater(
      usecase.rebalance(
        RebalancePlanBudget(
          parentId: parent.id,
          children: [
            PlanBudgetAllocationChange(
              childId: food.id,
              amountCents: 1000,
              ownAmountCents: 1000,
            ),
            PlanBudgetAllocationChange(
              childId: travel.id,
              amountCents: 9000,
              ownAmountCents: 9000,
            ),
          ],
        ),
      ),
      throwsArgumentError,
    );
    expect(session.planBudgetView.byId(food.id)?.amountCents, 3000);
    expect(session.planBudgetView.byId(travel.id)?.amountCents, 2000);

    await usecase.rebalance(
      RebalancePlanBudget(
        parentId: parent.id,
        children: [
          PlanBudgetAllocationChange(
            childId: food.id,
            amountCents: 1000,
            ownAmountCents: 1000,
          ),
          PlanBudgetAllocationChange(
            childId: travel.id,
            amountCents: 4000,
            ownAmountCents: 4000,
          ),
        ],
      ),
    );
    expect(session.planBudgetView.byId(food.id)?.amountCents, 1000);
    expect(session.planBudgetView.byId(travel.id)?.amountCents, 4000);
    expect(session.planBudgetView.availableAt(parent.id), 3000);

    await usecase.rebalance(
      RebalancePlanBudget(
        parentId: parent.id,
        children: [
          PlanBudgetAllocationChange(
            childId: travel.id,
            amountCents: 500,
            ownAmountCents: 500,
          ),
        ],
      ),
    );
    expect(session.planBudgetView.availableAt(parent.id), 6500);

    await usecase.rebalance(
      RebalancePlanBudget(
        parentId: parent.id,
        children: [
          PlanBudgetAllocationChange(
            childId: food.id,
            amountCents: 3500,
            ownAmountCents: 3500,
          ),
        ],
      ),
    );
    expect(session.planBudgetView.availableAt(parent.id), 4000);
    expect(
      session.evidence.decisions.whereType<PlanBudgetAllocationsRebalanced>(),
      hasLength(3),
    );
    expect(session.view.txnsOf(), isEmpty);
    expect(session.fundingAllocations, isEmpty);

    final encoded = session.evidence.decisions
        .whereType<PlanBudgetNodeCreated>()
        .first
        .toJson();
    final roundTrip = Op.fromJson(
      jsonDecode(jsonEncode(encoded)) as Map<String, Object?>,
    ) as PlanBudgetNodeCreated;
    expect(roundTrip.node.ownAmountCents, 2000);
  });

  test('逐日投影可与额度在同一个重分配决定中一起修改', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '专项预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _day(15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '当天费用',
        direction: PlanBudgetDirection.outflow,
        amountCents: 6000,
        period: _day(15),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 15),
              amountCents: 6000,
            ),
          ],
        ),
      ),
    );

    await expectLater(
      usecase.rebalance(
        RebalancePlanBudget(
          parentId: parent.id,
          children: [
            PlanBudgetAllocationChange(
              childId: child.id,
              amountCents: 7000,
              ownAmountCents: 7000,
            ),
          ],
        ),
      ),
      throwsArgumentError,
    );

    await usecase.rebalance(
      RebalancePlanBudget(
        parentId: parent.id,
        children: [
          PlanBudgetAllocationChange.withProjection(
            childId: child.id,
            amountCents: 7000,
            ownAmountCents: 7000,
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: DateTime(2026, 12, 15),
                  amountCents: 7000,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    expect(session.planBudgetView.byId(child.id)?.amountCents, 7000);
    expect(
      session.planBudgetDay(DateTime(2026, 12, 15)).amountOf(child.id),
      7000,
    );
    expect(
      session.evidence.decisions.whereType<PlanBudgetAllocationsRebalanced>(),
      hasLength(1),
    );
    final rebalance = session.evidence.decisions
        .whereType<PlanBudgetAllocationsRebalanced>()
        .single;
    expect(_roundTrip(rebalance).toJson(), rebalance.toJson());
    expect(
      session.planBudgetHistory(child.id).last.action,
      PlanBudgetHistoryAction.allocationsRebalanced,
    );
  });
}
