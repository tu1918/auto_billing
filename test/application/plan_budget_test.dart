import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod day(DateTime value) =>
    PlanBudgetPeriod(start: value, end: value);

void main() {
  test('PB-01 收入和支出通过同一个创建方法形成同一种节点', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);

    final income = await usecase.create(
      CreatePlanBudget(
        title: '十二月收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 800000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final expense = await usecase.create(
      CreatePlanBudget(
        title: '今天午饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 3500,
        period: day(DateTime(2026, 12, 15)),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 15),
              amountCents: 3500,
            ),
          ],
        ),
      ),
    );

    expect(
      session.planBudgetView.byId(income.id)?.direction,
      PlanBudgetDirection.inflow,
    );
    expect(
      session.planBudgetView.byId(expense.id)?.direction,
      PlanBudgetDirection.outflow,
    );
    expect(session.view.txnsOf(), isEmpty);
  });

  test('PB-02 子节点创建同时占用父预算并继承平摊规则', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '十二月生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 120000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    final child = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 15),
        ),
      ),
    );

    expect(session.planBudgetView.byId(child.id)?.projection, isNull);
    expect(session.planBudgetView.availableAt(parent.id), 70000);
    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeCreated>(),
      hasLength(2),
    );
  });

  test('PB-03 越级金额、方向错配和日期越界都不会留下半成品', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '十二月生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    await expectLater(
      usecase.create(
        CreatePlanBudget(
          parentId: parent.id,
          title: '超额',
          direction: PlanBudgetDirection.outflow,
          amountCents: 10001,
          period: day(DateTime(2026, 12, 2)),
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      usecase.create(
        CreatePlanBudget(
          parentId: parent.id,
          title: '错误方向',
          direction: PlanBudgetDirection.inflow,
          amountCents: 100,
          period: day(DateTime(2026, 12, 2)),
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      usecase.create(
        CreatePlanBudget(
          parentId: parent.id,
          title: '期间越界',
          direction: PlanBudgetDirection.outflow,
          amountCents: 100,
          period: day(DateTime(2027, 1, 1)),
        ),
      ),
      throwsArgumentError,
    );

    expect(
      session.evidence.decisions.whereType<PlanBudgetNodeCreated>(),
      hasLength(1),
    );
    expect(session.planBudgetView.availableAt(parent.id), 10000);
  });

  test('PB-04 逐日金额必须恰好投影完节点预算，并可往返序列化', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final ref = await usecase.create(
      CreatePlanBudget(
        title: '两次聚餐',
        direction: PlanBudgetDirection.outflow,
        amountCents: 30000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 10),
          end: DateTime(2026, 12, 20),
        ),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 10),
              amountCents: 10000,
            ),
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 20),
              amountCents: 20000,
            ),
          ],
        ),
      ),
    );

    final op = session.evidence.decisions
        .whereType<PlanBudgetNodeCreated>()
        .single;
    final decoded = Op.fromJson(
      jsonDecode(jsonEncode(op.toJson())) as Map<String, Object?>,
    );
    expect(decoded, isA<PlanBudgetNodeCreated>());
    expect((decoded as PlanBudgetNodeCreated).node.id, ref.id);
    expect(
      (decoded.node.projection as PlanBudgetByDayProjection).entries,
      hasLength(2),
    );
  });

  test('PB-05 平摊精确到分，余数由最后一天承接', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final ref = await usecase.create(
      CreatePlanBudget(
        title: '三天预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 3),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    expect(session.planBudgetDay(DateTime(2026, 12, 1)).amountOf(ref.id), 3333);
    expect(session.planBudgetDay(DateTime(2026, 12, 2)).amountOf(ref.id), 3333);
    expect(session.planBudgetDay(DateTime(2026, 12, 3)).amountOf(ref.id), 3334);
  });

  test('PB-06 父级只汇总子计划，未分配额度不冒充每日支出', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '十二月生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 120000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final food = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 31000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
      ),
    );
    final travel = await usecase.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '一次出行',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 15),
          end: DateTime(2026, 12, 15),
        ),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 15),
              amountCents: 5000,
            ),
          ],
        ),
      ),
    );

    final ordinaryDay = session.planBudgetDay(DateTime(2026, 12, 10));
    expect(ordinaryDay.amountOf(food.id), 1000);
    expect(ordinaryDay.amountOf(travel.id), 0);
    expect(ordinaryDay.amountOf(parent.id), 1000);
    expect(
      ordinaryDay.totalOf(PlanBudgetDirection.outflow, session.planBudgetView),
      1000,
    );

    final travelDay = session.planBudgetDay(DateTime(2026, 12, 15));
    expect(travelDay.amountOf(food.id), 1000);
    expect(travelDay.amountOf(travel.id), 5000);
    expect(travelDay.amountOf(parent.id), 6000);
    expect(
      travelDay.totalOf(PlanBudgetDirection.outflow, session.planBudgetView),
      6000,
    );
  });

  test('PB-07 收入树和支出树分别汇总，父级金额不会再加进全树总额', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final expense = await usecase.create(
      CreatePlanBudget(
        title: '本月支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 1),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await usecase.create(
      CreatePlanBudget(
        parentId: expense.id,
        title: '本月支出中的一天',
        direction: PlanBudgetDirection.outflow,
        amountCents: 6000,
        period: day(DateTime(2026, 12, 1)),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final income = await usecase.create(
      CreatePlanBudget(
        title: '本月收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 20000,
        period: day(DateTime(2026, 12, 1)),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    final view = session.planBudgetDay(DateTime(2026, 12, 1));
    expect(
      view.totalOf(PlanBudgetDirection.outflow, session.planBudgetView),
      6000,
    );
    expect(
      view.totalOf(PlanBudgetDirection.inflow, session.planBudgetView),
      20000,
    );
    expect(view.amountOf(income.id), 20000);
  });
}
