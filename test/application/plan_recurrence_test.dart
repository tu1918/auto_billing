import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/plan_recurrence_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

DateTime _date(int year, int month, int day) => DateTime(year, month, day);

void main() {
  test('月度周期保持原锚点并被短月钳制，期次连续且不超过次数上限', () {
    final rule = PlanRecurrenceRule(
      id: 'rule',
      title: '月末',
      direction: PlanBudgetDirection.outflow,
      amountCents: 1000,
      ownAmountCents: 1000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      anchorDate: _date(2027, 1, 31),
      maxOccurrences: 3,
      placement: PlanRecurrencePlacement.spread,
      effectiveFrom: _date(2027, 1, 31),
    );

    final slots = planRecurrenceSlots(rule, _date(2027, 6, 1));
    expect(slots.map((slot) => slot.period.start), [
      _date(2027, 1, 31),
      _date(2027, 2, 28),
      _date(2027, 3, 31),
    ]);
    // 预算规则的期次是一个完整预算周期，额度要在整段里平摊与结转。
    expect(slots[0].period.end, _date(2027, 2, 27));
    expect(slots[1].period.end, _date(2027, 3, 30));
    expect(slots[2].period.end, _date(2027, 4, 29));

    // 收支 / 往来 / 目标类期次是「哪一天该发生」的一件事：起止日期落在同一天。
    final planRule = PlanRecurrenceRule(
      id: 'rule',
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 1000,
      ownAmountCents: 1000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      anchorDate: _date(2027, 1, 31),
      placement: PlanRecurrencePlacement.onStartDay,
      effectiveFrom: _date(2027, 1, 31),
      defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
    );
    final planSlots = planRecurrenceSlots(planRule, _date(2027, 6, 1));
    expect(planSlots.map((slot) => slot.period.start), [
      _date(2027, 1, 31),
      _date(2027, 2, 28),
      _date(2027, 3, 31),
      _date(2027, 4, 30),
      _date(2027, 5, 31),
    ]);
    for (final slot in planSlots) {
      expect(slot.period.end, slot.period.start);
    }
  });

  test('规则总期数只看规则：次数上限 / 结束日 / 长期', () {
    PlanRecurrenceRule rule({
      int? maxOccurrences,
      DateTime? endingOn,
      PlanRecurrenceUnit unit = PlanRecurrenceUnit.month,
    }) => PlanRecurrenceRule(
      id: 'rule',
      title: '测试',
      direction: PlanBudgetDirection.outflow,
      amountCents: 1000,
      ownAmountCents: 1000,
      unit: unit,
      interval: 1,
      anchorDate: _date(2026, 12, 16),
      endingOn: endingOn,
      maxOccurrences: maxOccurrences,
      placement: PlanRecurrencePlacement.spread,
      effectiveFrom: _date(2026, 12, 16),
    );

    expect(planRecurrenceTotalCount(rule()), isNull);
    expect(planRecurrenceTotalCount(rule(maxOccurrences: 12)), 12);
    expect(planRecurrenceTotalCount(rule(endingOn: _date(2027, 12, 16))), 13);
    // 次数上限与结束日同时存在时取更早收口的那个。
    expect(
      planRecurrenceTotalCount(
        rule(maxOccurrences: 5, endingOn: _date(2027, 12, 16)),
      ),
      5,
    );
    expect(
      planRecurrenceTotalCount(
        rule(endingOn: _date(2026, 12, 20), unit: PlanRecurrenceUnit.day),
      ),
      5,
    );
    // 剩余期次只看规则：长期没有总数，有截止日 / 次数上限才报剩余个数。
    expect(planRecurrenceRemainingCount(rule(), _date(2026, 12, 16)), isNull);
    expect(
      1,
      planRecurrenceRemainingCount(rule(maxOccurrences: 3), _date(2027, 1, 16)),
    );
    expect(
      planRecurrenceRemainingCount(
        rule(endingOn: _date(2027, 2, 16)),
        _date(2026, 12, 16),
      ),
      2,
    );
  });

  test('按需物化普通节点、附带语义，重复运行不生成第二份', () async {
    final (session, _) = await planningSession();
    final usecase = PlanRecurrenceUseCase(session: session);
    final ruleId = await usecase.create(
      CreatePlanRecurrence(
        title: '每月生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 310000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: _date(2026, 12, 1),
        maxOccurrences: 3,
        defaults: const PlanRecurrenceDefaults(
        ),
      ),
    );

    final first = await usecase.materialize(
      MaterializePlanRecurrence(ruleId: ruleId, throughDay: _date(2027, 1, 15)),
    );
    final second = await usecase.materialize(
      MaterializePlanRecurrence(ruleId: ruleId, throughDay: _date(2027, 1, 15)),
    );

    expect(first, 2);
    expect(second, 0);
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(2));
    expect(occurrences.map((value) => value.period.start), [
      _date(2026, 12, 1),
      _date(2027, 1, 1),
    ]);
    for (final occurrence in occurrences) {
      final node = session.planBudgetView.byId(occurrence.nodeId)!;
      expect(node.title, '每月生活费');
      expect(node.amountCents, 310000);
      expect(node.parentId, isNull);
    }
    expect(
      session
          .planBudgetDay(_date(2026, 12, 1))
          .amountOf(occurrences.first.nodeId),
      10000,
    );
    expect(session.view.txnsOf(), isEmpty);

    final materialized = session.evidence.decisions
        .whereType<PlanRecurrenceMaterialized>()
        .single;
    expect(Op.fromJson(materialized.toJson()).toJson(), materialized.toJson());
    final created = session.evidence.decisions
        .whereType<PlanRecurrenceRuleCreated>()
        .single;
    expect(Op.fromJson(created.toJson()).toJson(), created.toJson());
  });

  test('按区间一次补齐所有规则的期次，重复调用不生成第二份', () async {
    final (session, _) = await planningSession();
    final usecase = PlanRecurrenceUseCase(session: session);
    final salary = await usecase.create(
      CreatePlanRecurrence(
        title: '工资',
        direction: PlanBudgetDirection.inflow,
        amountCents: 1500000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: _date(2026, 12, 10),
      ),
    );
    final rent = await usecase.create(
      CreatePlanRecurrence(
        title: '房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 420000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: _date(2026, 12, 20),
      ),
    );

    final created = await usecase.materializeAllThrough(_date(2027, 2, 1));
    expect(created, 4);
    expect(
      session.planRecurrences.occurrencesOf(salary).map((o) => o.period.start),
      [_date(2026, 12, 10), _date(2027, 1, 10)],
    );
    expect(
      session.planRecurrences.occurrencesOf(rent).map((o) => o.period.start),
      [_date(2026, 12, 20), _date(2027, 1, 20)],
    );

    expect(await usecase.materializeAllThrough(_date(2027, 2, 1)), 0);
    expect(await usecase.materializeAllThrough(_date(2027, 3, 1)), 2);
  });

  test('规则修订只影响尚未物化的生效期次，停止后不再生成', () async {
    final (session, _) = await planningSession();
    final usecase = PlanRecurrenceUseCase(session: session);
    final ruleId = await usecase.create(
      CreatePlanRecurrence(
        title: '月度预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 31000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: _date(2026, 12, 1),
        maxOccurrences: 4,
      ),
    );
    await usecase.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: _date(2026, 12, 31),
      ),
    );

    await usecase.revise(
      RevisePlanRecurrence(
        ruleId: ruleId,
        effectiveFrom: _date(2027, 1, 1),
        title: '调整后的月度预算',
        amountCents: 62000,
        ownAmountCents: 62000,
        placement: PlanRecurrencePlacement.spread,
        maxOccurrences: 4,
      ),
    );
    await usecase.stop(
      StopPlanRecurrence(ruleId: ruleId, effectiveOn: _date(2027, 3, 1)),
    );
    await usecase.materialize(
      MaterializePlanRecurrence(ruleId: ruleId, throughDay: _date(2027, 4, 30)),
    );

    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(3));
    expect(
      session.planBudgetView.byId(occurrences[0].nodeId)?.amountCents,
      31000,
    );
    expect(
      session.planBudgetView.byId(occurrences[1].nodeId)?.amountCents,
      62000,
    );
    expect(
      session.planBudgetView.byId(occurrences[1].nodeId)?.title,
      '调整后的月度预算',
    );
    expect(
      session.planBudgetView.byId(occurrences[2].nodeId)?.amountCents,
      62000,
    );
    final revised = session.evidence.decisions
        .whereType<PlanRecurrenceRuleRevised>()
        .single;
    final stopped = session.evidence.decisions
        .whereType<PlanRecurrenceRuleStopped>()
        .single;
    expect(Op.fromJson(revised.toJson()).toJson(), revised.toJson());
    expect(Op.fromJson(stopped.toJson()).toJson(), stopped.toJson());
  });

  test('按发生日安排全部金额，非法规则不会留下任何事件', () async {
    final (session, _) = await planningSession();
    final usecase = PlanRecurrenceUseCase(session: session);
    final ruleId = await usecase.create(
      CreatePlanRecurrence(
        title: '周收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
        unit: PlanRecurrenceUnit.week,
        anchorDate: _date(2026, 12, 1),
        maxOccurrences: 1,
        placement: PlanRecurrencePlacement.onStartDay,
      ),
    );
    await usecase.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: _date(2026, 12, 31),
      ),
    );
    final nodeId = session.planRecurrences.occurrencesOf(ruleId).single.nodeId;
    expect(session.planBudgetDay(_date(2026, 12, 1)).amountOf(nodeId), 100000);
    expect(session.planBudgetDay(_date(2026, 12, 2)).amountOf(nodeId), 0);

    await expectLater(
      usecase.create(
        CreatePlanRecurrence(
          title: '非法',
          direction: PlanBudgetDirection.outflow,
          amountCents: 100,
          ownAmountCents: 101,
          unit: PlanRecurrenceUnit.month,
          anchorDate: _date(2026, 12, 1),
        ),
      ),
      throwsArgumentError,
    );
    expect(
      session.evidence.decisions.whereType<PlanRecurrenceRuleCreated>(),
      hasLength(1),
    );
  });
  test('停止规则时一并关闭未来已物化期次', () async {
    final (session, _) = await planningSession(now: DateTime(2027, 1, 15));
    final usecase = PlanRecurrenceUseCase(session: session);
    final ruleId = await usecase.create(
      CreatePlanRecurrence(
        title: '房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: _date(2027, 1, 5),
        placement: PlanRecurrencePlacement.onStartDay,
      ),
    );
    await usecase.materialize(
      MaterializePlanRecurrence(ruleId: ruleId, throughDay: _date(2027, 4, 30)),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(4));

    final closed = await usecase.stopAndCloseFuture(
      ruleId: ruleId,
      effectiveOn: _date(2027, 2, 5),
    );
    expect(closed, 3);
    final lifecycle = session.planBudgetLifecycleOn(DateTime(2027, 2, 5));
    expect(
      lifecycle.isActive(session.planBudgetView, occurrences[1].nodeId),
      isFalse,
    );
    expect(
      lifecycle.isActive(session.planBudgetView, occurrences[2].nodeId),
      isFalse,
    );
    expect(session.planRecurrences.stoppedOn[ruleId], DateTime(2027, 2, 5));
  });
}
