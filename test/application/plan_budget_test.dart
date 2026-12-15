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
    expect(session.view.txns, isEmpty);
  });

  test('PB-02 子节点创建同时占用父预算并继承平摊规则', () async {
    final (session, _) = await planningSession();
    final usecase = PlanBudgetUseCase(session: session);
    final parent = await usecase.create(
      CreatePlanBudget(
        title: '十二月生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 120000,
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
}
