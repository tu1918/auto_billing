import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/derive_plan_budget.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod month(DateTime start) => PlanBudgetPeriod(
  start: start,
  end: DateTime(start.year, start.month + 1, 0),
);

void main() {
  test('createTree 把根和明细写进同一棵树', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final ref = await PlanBudgetUseCase(session: session).createTree(
      CreatePlanBudgetTree(
        root: CreatePlanBudget(
          title: '本月预算',
          direction: PlanBudgetDirection.outflow,
          amountCents: 100000,
          ownAmountCents: 20000,
          period: month(DateTime(2026, 12, 1)),
          projection: const PlanBudgetStraightLineProjection(),
        ),
        children: [
          CreatePlanBudget(
            title: '房租',
            direction: PlanBudgetDirection.outflow,
            amountCents: 30000,
            period: PlanBudgetPeriod(
              start: DateTime(2026, 12, 5),
              end: DateTime(2026, 12, 5),
            ),
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: DateTime(2026, 12, 5),
                  amountCents: 30000,
                ),
              ],
            ),
          ),
          CreatePlanBudget(
            title: '吃饭',
            direction: PlanBudgetDirection.outflow,
            amountCents: 50000,
            period: month(DateTime(2026, 12, 1)),
            projection: const PlanBudgetStraightLineProjection(),
          ),
        ],
      ),
    );

    final tree = derivePlanBudgetView(session.evidence);
    expect(tree.byId(ref.id)!.amountCents, 100000);
    expect(tree.ownAmountAt(ref.id), 20000);
    expect(tree.allocatedByParent(ref.id), 80000);
    expect(tree.availableAt(ref.id), 0);
    expect(tree.childrenOf(ref.id).map((node) => node.title).toSet(), {
      '房租',
      '吃饭',
    });
  });

  test('fundFromAncestors 沿父链借调未分配额度', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final usecase = PlanBudgetUseCase(session: session);
    final root = await usecase.create(
      CreatePlanBudget(
        title: '年度预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 1, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final parent = await usecase.create(
      CreatePlanBudget(
        parentId: root.id,
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 60000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 1, 1),
          end: DateTime(2026, 12, 31),
        ),
      ),
    );
    final leaf = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '日常吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 60000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 1, 1),
          end: DateTime(2026, 12, 31),
        ),
      ),
    );
    expect(derivePlanBudgetView(session.evidence).availableAt(parent.id), 0);

    final extra = await usecase.create(
      CreatePlanBudget(
        parentId: leaf.id,
        title: '聚餐',
        direction: PlanBudgetDirection.outflow,
        amountCents: 30000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 6, 1),
          end: DateTime(2026, 6, 30),
        ),
        projection: const PlanBudgetStraightLineProjection(),
        fundFromAncestors: true,
      ),
    );

    final tree = derivePlanBudgetView(session.evidence);
    expect(tree.byId(extra.id)!.parentId, leaf.id);
    expect(tree.byId(parent.id)!.amountCents, 90000);
    expect(tree.byId(leaf.id)!.amountCents, 90000);
    expect(tree.availableAt(root.id), 10000);
    expect(tree.availableAt(parent.id), 0);
    expect(tree.availableAt(leaf.id), 0);
  });

  test('没有 fundFromAncestors 时仍拒绝超额子计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '父预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 10000,
        period: month(DateTime(2026, 12, 1)),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    expect(
      () => usecase.create(
        CreatePlanBudget(
          parentId: parent.id,
          title: '子预算',
          direction: PlanBudgetDirection.outflow,
          amountCents: 20000,
          period: month(DateTime(2026, 12, 1)),
        ),
      ),
      throwsArgumentError,
    );
  });

  test('sealTree 关闭根和全部后代', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final usecase = PlanBudgetUseCase(session: session);
    final root = await usecase.createTree(
      CreatePlanBudgetTree(
        root: CreatePlanBudget(
          title: '预算',
          direction: PlanBudgetDirection.outflow,
          amountCents: 100000,
          ownAmountCents: 0,
          period: month(DateTime(2026, 12, 1)),
          projection: const PlanBudgetStraightLineProjection(),
        ),
        children: [
          CreatePlanBudget(
            title: '子项',
            direction: PlanBudgetDirection.outflow,
            amountCents: 100000,
            period: month(DateTime(2026, 12, 1)),
            projection: const PlanBudgetStraightLineProjection(),
          ),
        ],
      ),
    );
    expect(session.budgetNow.envelopes, hasLength(1));

    expect(
      await usecase.sealTree(
        SealPlanBudget(nodeId: root.id, effectiveOn: DateTime(2026, 12, 15)),
      ),
      2,
    );
    expect(session.budgetNow.envelopes, isEmpty);
    expect(
      derivePlanBudgetLifecycleView(
        evidence: session.evidence,
        day: DateTime(2026, 12, 15),
      ).closedNodeIds,
      hasLength(2),
    );
  });

  test('预算兼容视图只收 usage=budget 的根节点', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final usecase = PlanBudgetUseCase(session: session);
    final budget = await usecase.create(
      CreatePlanBudget(
        title: '日常预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: month(DateTime(2026, 12, 1)),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final goal = await usecase.create(
      CreatePlanBudget(
        title: '买电脑',
        direction: PlanBudgetDirection.outflow,
        amountCents: 800000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2027, 6, 1),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: budget.id,
        commitment: CommitmentKind.discretionary,
        usage: PlanUsage.budget,
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: goal.id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.goal,
      ),
    );

    expect(session.budgetNow.envelopes.map((item) => item.planId), [budget.id]);
  });

  test('预算卡汇总事项的已承诺与预计', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final usecase = PlanBudgetUseCase(session: session);
    final root = await usecase.createTree(
      CreatePlanBudgetTree(
        root: CreatePlanBudget(
          title: '日常预算',
          direction: PlanBudgetDirection.outflow,
          amountCents: 50000,
          ownAmountCents: 0,
          period: month(DateTime(2026, 12, 1)),
          projection: const PlanBudgetStraightLineProjection(),
        ),
        children: [
          CreatePlanBudget(
            title: '房租',
            direction: PlanBudgetDirection.outflow,
            amountCents: 30000,
            period: PlanBudgetPeriod(
              start: DateTime(2026, 12, 5),
              end: DateTime(2026, 12, 5),
            ),
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: DateTime(2026, 12, 5),
                  amountCents: 30000,
                ),
              ],
            ),
          ),
          CreatePlanBudget(
            title: '聚餐',
            direction: PlanBudgetDirection.outflow,
            amountCents: 20000,
            period: PlanBudgetPeriod(
              start: DateTime(2026, 12, 20),
              end: DateTime(2026, 12, 20),
            ),
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: DateTime(2026, 12, 20),
                  amountCents: 20000,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final semantics = PlanSemanticsUseCase(session: session);
    await semantics.configure(
      ConfigurePlanSemantics(
        nodeId: root.id,
        commitment: CommitmentKind.discretionary,
        usage: PlanUsage.budget,
      ),
    );
    final children = session.planBudgetView.childrenOf(root.id).toList();
    await semantics.configure(
      ConfigurePlanSemantics(
        nodeId: children[0].id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.activity,
      ),
    );
    await semantics.configure(
      ConfigurePlanSemantics(
        nodeId: children[1].id,
        commitment: CommitmentKind.discretionary,
        usage: PlanUsage.activity,
      ),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.committedCents, 30000);
    expect(envelope.forecastCents, 20000);

    await usecase.sealTree(
      SealPlanBudget(
        nodeId: children[0].id,
        effectiveOn: DateTime(2026, 12, 15),
      ),
    );
    final afterDelete = session.budgetNow.envelopes.single;
    expect(afterDelete.committedCents, 0);
    expect(afterDelete.forecastCents, 20000);
  });

  test('createTree 子项超总额时不留下任何节点', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await expectLater(
      PlanBudgetUseCase(session: session).createTree(
        CreatePlanBudgetTree(
          root: CreatePlanBudget(
            title: '预算',
            direction: PlanBudgetDirection.outflow,
            amountCents: 10000,
            ownAmountCents: 0,
            period: month(DateTime(2026, 12, 1)),
            projection: const PlanBudgetStraightLineProjection(),
          ),
          children: [
            CreatePlanBudget(
              title: '超出的明细',
              direction: PlanBudgetDirection.outflow,
              amountCents: 20000,
              period: month(DateTime(2026, 12, 1)),
              projection: const PlanBudgetStraightLineProjection(),
            ),
          ],
        ),
      ),
      throwsArgumentError,
    );
    expect(session.planBudgetView.nodes, isEmpty);
  });

  test('删除预算后明细不再出现在规划收支里', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final usecase = PlanBudgetUseCase(session: session);
    final root = await usecase.createTree(
      CreatePlanBudgetTree(
        root: CreatePlanBudget(
          title: '预算',
          direction: PlanBudgetDirection.outflow,
          amountCents: 10000,
          ownAmountCents: 0,
          period: month(DateTime(2026, 12, 1)),
          projection: const PlanBudgetStraightLineProjection(),
        ),
        children: [
          CreatePlanBudget(
            title: '明细',
            direction: PlanBudgetDirection.outflow,
            amountCents: 10000,
            period: PlanBudgetPeriod(
              start: DateTime(2026, 12, 10),
              end: DateTime(2026, 12, 10),
            ),
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: DateTime(2026, 12, 10),
                  amountCents: 10000,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final child = session.planBudgetView.childrenOf(root.id).single;
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: child.id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.activity,
      ),
    );
    expect(
      session.planning.flows.map((flow) => flow.spec.id),
      contains(child.id),
    );

    await usecase.sealTree(
      SealPlanBudget(nodeId: root.id, effectiveOn: DateTime(2026, 12, 15)),
    );
    expect(
      session.planning.flows.map((flow) => flow.spec.id),
      isNot(contains(child.id)),
    );
  });
}
