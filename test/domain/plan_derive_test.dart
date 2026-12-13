// test/domain/plan_derive_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/planning_view.dart';

final now = DateTime(2026, 11, 22, 12);

PlannedFlowSpec flow(
  String id,
  int cents,
  DateTime at, {
  PlanKind kind = PlanKind.expense,
}) => PlannedFlowSpec(
  id: id,
  kind: kind,
  title: id,
  amount: AmountPolicy.fixed(cents),
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
  expectedAt: at,
);

FutureFlowAdded added(PlannedFlowSpec spec, {String? planId}) =>
    FutureFlowAdded(
      id: '${spec.id}-op',
      deviceId: 'dev',
      recordedAt: now,
      spec: spec,
      planId: planId,
    );

PlanCreated plan(String id, PlanSpec spec) => PlanCreated(
  id: id,
  deviceId: 'dev',
  recordedAt: now,
  planId: id,
  spec: spec,
);

PlanSavedAdjusted saved(String planId, int cents) => PlanSavedAdjusted(
  id: 'saved-$planId-$cents',
  deviceId: 'dev',
  recordedAt: now,
  planId: planId,
  deltaCents: cents,
);

PlanMemberMoved moved(PlanMemberKind kind, String memberId, String? planId) =>
    PlanMemberMoved(
      id: 'moved-$kind-$memberId-$planId',
      deviceId: 'dev',
      recordedAt: now,
      memberKind: kind,
      memberId: memberId,
      planId: planId,
    );

PlanSpec goal(int cents, {DateTime? endAt, int? periodic}) => PlanSpec(
  title: 'goal',
  targetCents: cents,
  targetDirection: PlanTargetDirection.inflow,
  endAt: endAt,
  periodicSaveCents: periodic,
);

void main() {
  test('PLD-01 归属：创建时带规划，移动 op 覆盖，规则整体跟随', () {
    final planning = derivePlanning(
      fold([
        plan(
          'p1',
          PlanSpec(
            title: '日本旅行',
            startAt: DateTime(2026, 12, 1),
            endAt: DateTime(2026, 12, 31),
            targetCents: 2000000,
            targetDirection: PlanTargetDirection.outflow,
          ),
        ),
        added(flow('f1', 300000, DateTime(2026, 12, 10)), planId: 'p1'),
        added(flow('f2', 400000, DateTime(2026, 12, 11)), planId: 'p1'),
        RecurringRuleCreated(
          id: 'r1',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'r1',
          version: RecurringRuleVersion(
            effectiveFrom: DateTime(2026, 12, 5),
            kind: PlanKind.expense,
            title: '保险',
            amount: AmountPolicy.fixed(100000),
            recurrence: const RecurrenceSpec(
              interval: 1,
              unit: RecurrenceUnit.month,
            ),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
          ),
        ),
        moved(PlanMemberKind.rule, 'r1', 'p1'),
        moved(PlanMemberKind.flow, 'f2', null),
      ]),
      now: now,
    );
    expect(planning.plans.single.closed, isFalse);
    expect(planning.flows.firstWhere((f) => f.spec.id == 'f1').planId, 'p1');
    expect(planning.flows.firstWhere((f) => f.spec.id == 'f2').planId, isNull);
    expect(planning.ruleById('r1')!.planId, 'p1');
    final occurrences = planning.flows.where(
      (f) => f.spec.sourceRuleId == 'r1',
    );
    expect(occurrences, isNotEmpty);
    expect(occurrences.every((f) => f.planId == 'p1'), isTrue);
    expect(planning.referencedPlans, contains('p1'));
  });

  test('PLD-02 留存按 op 累计，结束后仍有记录', () {
    final planning = derivePlanning(
      fold([
        plan('p1', goal(1000000)),
        saved('p1', 100000),
        saved('p1', 50000),
        saved('p1', -30000),
      ]),
      now: now,
    );
    expect(planning.savedByPlan['p1'], 120000);
  });

  test('PLD-03 已结算按证据全量累计，不受派生窗口限制', () {
    final oldDate = DateTime(2025, 9, 5);
    final planning = derivePlanning(
      fold([
        plan(
          'p1',
          PlanSpec(
            title: '房贷',
            targetCents: 9600000,
            targetDirection: PlanTargetDirection.outflow,
          ),
        ),
        RecurringRuleCreated(
          id: 'r1',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'r1',
          version: RecurringRuleVersion(
            effectiveFrom: oldDate,
            kind: PlanKind.expense,
            title: '月供利息',
            amount: AmountPolicy.fixed(100000),
            recurrence: const RecurrenceSpec(
              interval: 1,
              unit: RecurrenceUnit.month,
            ),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
          ),
        ),
        moved(PlanMemberKind.rule, 'r1', 'p1'),
        FutureFlowSettlementLinked(
          id: 'link',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: recurringFlowId('r1', oldDate),
          txnId: 'txn:old',
          amountCents: 100000,
        ),
      ]),
      now: now,
    );
    // 窗口外的那一期不生成，但结算金额仍然记到规划上。
    expect(planning.flows.where((f) => f.spec.expectedAt == oldDate), isEmpty);
    final settled = planning.settledByPlan['p1']!;
    expect(settled.outCents, 100000);
    expect(settled.expenseCents, 100000);
    expect(planning.settledTxnIds, contains('txn:old'));
  });

  test('PLD-04 资金来源：外部优先，剩余默认由日常承担并按月反推', () {
    final planning = derivePlanning(
      fold([
        plan('a', goal(5000000, endAt: DateTime(2027, 9, 22))),
        saved('a', 1000000),
        added(
          flow('bonus', 1000000, DateTime(2027, 1, 31), kind: PlanKind.income),
          planId: 'a',
        ),
        plan('b', goal(5000000, endAt: DateTime(2027, 9, 22))),
        plan('c', goal(3000000, endAt: DateTime(2027, 9, 22))),
        saved('c', 4000000),
        plan('d', goal(2000000, endAt: DateTime(2027, 1, 31))),
        added(
          flow('late', 2000000, DateTime(2027, 2, 15), kind: PlanKind.income),
          planId: 'd',
        ),
      ]),
      now: now,
    );
    final a = planning.fundingOf('a')!;
    expect(a.needCents, 5000000);
    expect(a.savedCents, 1000000);
    expect(a.expectedExternalCents, 1000000);
    expect(a.externalCents, 2000000);
    expect(a.dailyNeedCents, 3000000);
    expect(a.deadline, DateTime(2027, 9, 22));
    expect(a.monthlyContributionCents, 300000);

    // 外部为 0：全部从日常预算出。
    expect(planning.fundingOf('b')!.monthlyContributionCents, 500000);

    // 外部已经覆盖：不挤占日常预算。
    final c = planning.fundingOf('c')!;
    expect(c.dailyNeedCents, 0);
    expect(c.monthlyContributionCents, 0);
    expect(c.externalCents, 3000000);

    // 截止日之后才到的专款不算外部；2 个月零 9 天按 3 期。
    final d = planning.fundingOf('d')!;
    expect(d.expectedExternalCents, 0);
    expect(d.monthlyContributionCents, 666667);
  });

  test('PLD-05 没有截止日时按每月计划留存反推预计达成日', () {
    final planning = derivePlanning(
      fold([plan('p', goal(3000000, periodic: 250000)), saved('p', 500000)]),
      now: now,
    );
    final funding = planning.fundingOf('p')!;
    expect(funding.dailyNeedCents, 2500000);
    expect(funding.monthlyContributionCents, 250000);
    expect(funding.deadline, isNull);
    expect(funding.expectedDate, DateTime(2027, 9, 22));
  });

  test('PLD-06 提前留存的支出型：已结流出从留存里扣；按期直付不产生留存', () {
    PlanningView derive({required bool sinking}) => derivePlanning(
      fold([
        plan(
          'trip',
          PlanSpec(
            title: '日本旅行',
            startAt: DateTime(2027, 1, 20),
            endAt: DateTime(2027, 1, 27),
            targetCents: 2000000,
            targetDirection: PlanTargetDirection.outflow,
            sinkingMode: sinking,
          ),
        ),
        saved('trip', 500000),
        added(flow('hotel', 300000, DateTime(2027, 1, 21)), planId: 'trip'),
        FutureFlowSettlementLinked(
          id: 'link',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'hotel',
          txnId: 'txn:hotel',
          amountCents: 300000,
        ),
      ]),
      now: now,
    );

    final sinking = derive(sinking: true).fundingOf('trip')!;
    expect(sinking.savedCents, 200000);
    expect(sinking.needCents, 2000000);
    expect(sinking.dailyNeedCents, 1800000);
    expect(sinking.deadline, DateTime(2027, 1, 20));
    expect(sinking.monthlyContributionCents, 900000);

    expect(derive(sinking: false).fundingOf('trip'), isNull);
  });
}
