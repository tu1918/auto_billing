import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/plan_budget_history.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod _period(int start, int end) => PlanBudgetPeriod(
  start: DateTime(2026, 12, start),
  end: DateTime(2026, 12, end),
);

DateTime _dec(int day) => DateTime(2026, 12, day);

Op _roundTrip(Op op) => Op.fromJson(op.toJson());

void main() {
  test('后续修订不重写生效日之前的每日计划', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final ref = await usecase.create(
      CreatePlanBudget(
        title: '三天预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        period: _period(1, 3),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    await usecase.revise(
      RevisePlanBudget(
        nodeId: ref.id,
        title: '调整后的三天预算',
        amountCents: 10000,
        period: _period(1, 3),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(day: _dec(1), amountCents: 3000),
            PlanBudgetAmountOnDay(day: _dec(2), amountCents: 3000),
            PlanBudgetAmountOnDay(day: _dec(3), amountCents: 4000),
          ],
        ),
        effectiveOn: _dec(3),
      ),
    );

    expect(session.planBudgetDay(_dec(1)).amountOf(ref.id), 3333);
    expect(session.planBudgetDay(_dec(2)).amountOf(ref.id), 3333);
    expect(session.planBudgetDay(_dec(3)).amountOf(ref.id), 4000);
    expect(session.planBudgetViewOn(_dec(2)).byId(ref.id)?.amountCents, 10000);
    expect(
      session.planBudgetView.byId(ref.id)?.projection,
      isA<PlanBudgetByDayProjection>(),
    );
    expect(session.planBudgetHistory(ref.id).map((entry) => entry.action), [
      PlanBudgetHistoryAction.created,
      PlanBudgetHistoryAction.revised,
    ]);
    final revision = session.evidence.decisions
        .whereType<PlanBudgetNodeRevised>()
        .single;
    expect(_roundTrip(revision).toJson(), revision.toJson());
  });

  test('分配变化从生效日开始，之前仍使用原额度', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '两天预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(15, 16),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final food = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 4000,
        period: _period(15, 16),
      ),
    );
    await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '交通',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _period(15, 16),
      ),
    );

    await usecase.rebalance(
      RebalancePlanBudget(
        parentId: parent.id,
        effectiveOn: _dec(16),
        children: [
          PlanBudgetAllocationChange(
            childId: food.id,
            amountCents: 6000,
            ownAmountCents: 6000,
          ),
        ],
      ),
    );

    expect(session.planBudgetDay(_dec(15)).amountOf(food.id), 2000);
    expect(session.planBudgetDay(_dec(16)).amountOf(food.id), 3000);
    expect(session.planBudgetViewOn(_dec(15)).byId(food.id)?.amountCents, 4000);
    expect(session.planBudgetViewOn(_dec(16)).byId(food.id)?.amountCents, 6000);
  });

  test('关闭父计划只清掉未来投影，重新打开后恢复且历史完整', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 8000,
        ownAmountCents: 0,
        period: _period(14, 21),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final food = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 8000,
        period: _period(14, 21),
      ),
    );

    await usecase.seal(
      SealPlanBudget(nodeId: parent.id, effectiveOn: _dec(16)),
    );
    expect(session.planBudgetDay(_dec(15)).amountOf(parent.id), 1000);
    expect(session.planBudgetDay(_dec(16)).amountOf(parent.id), 0);
    expect(session.planBudgetDay(_dec(16)).amountOf(food.id), 0);
    expect(session.planBudgetDay(_dec(17)).amountOf(food.id), 0);

    await usecase.reopen(
      ReopenPlanBudget(nodeId: parent.id, effectiveOn: _dec(18)),
    );
    expect(session.planBudgetDay(_dec(17)).amountOf(food.id), 0);
    expect(session.planBudgetDay(_dec(18)).amountOf(food.id), 1000);
    expect(session.planBudgetView.availableAt(parent.id), 0);
    expect(
      session.planBudgetHistory(parent.id).last.action,
      PlanBudgetHistoryAction.reopened,
    );

    await expectLater(
      usecase.reopen(
        ReopenPlanBudget(nodeId: parent.id, effectiveOn: _dec(18)),
      ),
      throwsArgumentError,
    );
    await expectLater(
      usecase.seal(SealPlanBudget(nodeId: parent.id, effectiveOn: _dec(15))),
      throwsArgumentError,
    );
  });

  test('同级移动同时释放旧父额度并占用新父额度，历史按日期读取', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final oldParent = await usecase.create(
      CreatePlanBudget(
        title: '旧预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(15, 16),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final newParent = await usecase.create(
      CreatePlanBudget(
        title: '新预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(15, 16),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await usecase.create(
      CreatePlanBudget(
        parentId: oldParent.id,
        title: '午饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 3000,
        period: _period(15, 16),
      ),
    );

    await usecase.move(
      MovePlanBudget(
        nodeId: child.id,
        newParentId: newParent.id,
        effectiveOn: _dec(16),
      ),
    );

    expect(
      session.planBudgetViewOn(_dec(15)).byId(child.id)?.parentId,
      oldParent.id,
    );
    expect(
      session.planBudgetViewOn(_dec(16)).byId(child.id)?.parentId,
      newParent.id,
    );
    expect(session.planBudgetDay(_dec(15)).amountOf(child.id), 1500);
    expect(session.planBudgetDay(_dec(16)).amountOf(child.id), 1500);
    expect(session.planBudgetView.availableAt(oldParent.id), 10000);
    expect(session.planBudgetView.availableAt(newParent.id), 7000);
    expect(session.view.txnsOf(), isEmpty);
    expect(session.fundingAllocations, isEmpty);
    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeMoved>(),
      hasLength(1),
    );
    final moved = session.evidence.decisions
        .whereType<PlanBudgetNodeMoved>()
        .single;
    expect(_roundTrip(moved).toJson(), moved.toJson());
  });

  test('移动拒绝额度不足、方向和后代循环，并且失败不留下事件', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '父预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(15, 15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '子预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(15, 15),
      ),
    );
    final small = await usecase.create(
      CreatePlanBudget(
        title: '小预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 1000,
        ownAmountCents: 0,
        period: _period(15, 15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final income = await usecase.create(
      CreatePlanBudget(
        title: '收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(15, 15),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    for (final target in [small.id, income.id, child.id]) {
      await expectLater(
        usecase.move(
          MovePlanBudget(
            nodeId: target == child.id ? parent.id : child.id,
            newParentId: target,
            effectiveOn: _dec(15),
          ),
        ),
        throwsArgumentError,
      );
    }
    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeMoved>(),
      isEmpty,
    );
    expect(session.planBudgetView.byId(child.id)?.parentId, parent.id);
  });
}
