import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

final now = DateTime(2026, 11, 22, 12);

RecurringRuleVersion rentVersion(
  DateTime effectiveFrom,
  int cents, {
  RecurrenceSpec recurrence = const RecurrenceSpec(
    interval: 1,
    unit: RecurrenceUnit.month,
  ),
}) => RecurringRuleVersion(
  effectiveFrom: effectiveFrom,
  direction: PlanDirection.outflow,
  title: '房租',
  amount: AmountPolicy.fixed(cents),
  recurrence: recurrence,
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
);

void main() {
  test('PD-01 周期规则生成稳定实例，同一期不重复', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
      ]),
      now: now,
    );
    final december = view.flows.where(
      (flow) =>
          flow.spec.occurrenceKey ==
          recurringOccurrenceKey('rule:rent', DateTime(2026, 12, 5)),
    );
    expect(december, hasLength(1));
    expect(december.single.spec.amount.expectedCents, 500000);
  });

  test('PD-02 金额修订只更新生效后的未结算实例', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
        RecurringRuleRevised(
          id: 'rev:1',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2027, 1, 1), 550000),
        ),
      ]),
      now: now,
    );
    final byMonth = {
      for (final flow in view.flows)
        if (flow.spec.expectedAt != null)
          '${flow.spec.expectedAt!.year}-${flow.spec.expectedAt!.month}':
              flow.spec.amount.expectedCents,
    };
    expect(byMonth['2026-12'], 500000);
    expect(byMonth['2027-1'], 550000);
  });

  test('PD-03 跳过和取消优先于日期状态', () {
    final view = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'flow:report',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'flow:report',
            direction: PlanDirection.inflow,
            title: '报销',
            amount: AmountPolicy.fixed(80000),
            timingCertainty: TimingCertainty.unknown,
            commitment: CommitmentKind.committed,
          ),
        ),
        FutureFlowSkipped(
          id: 'skip:report',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'flow:report',
        ),
      ]),
      now: now,
    );
    expect(view.flows.single.state, FutureFlowState.skipped);
    expect(view.flows.single.spec.expectedAt, isNull);
  });

  test('PD-04 排期改变时旧未来实例标为 superseded', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
        RecurringRuleRevised(
          id: 'rev:2',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(
            DateTime(2027, 1, 1),
            500000,
            recurrence: const RecurrenceSpec(
              interval: 2,
              unit: RecurrenceUnit.month,
            ),
          ),
        ),
      ]),
      now: now,
    );
    expect(
      view.flows
          .where(
            (flow) =>
                flow.spec.expectedAt == DateTime(2027, 1, 5) &&
                flow.state == FutureFlowState.superseded,
          )
          .length,
      1,
    );
    expect(
      view.flows.any(
        (flow) =>
            flow.spec.expectedAt == DateTime(2027, 2, 5) &&
            flow.state == FutureFlowState.planned,
      ),
      isTrue,
    );
  });

  test('PD-05 停止规则后不再生成新实例，已有实例保留', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(DateTime(2026, 12, 5), 500000),
        ),
        RecurringRuleStopped(
          id: 'stop:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          effectiveFrom: DateTime(2027, 1, 1),
        ),
      ]),
      now: now,
    );
    expect(view.flows.map((flow) => flow.spec.expectedAt), [
      DateTime(2026, 12, 5),
    ]);
    expect(view.rules.single.stoppedFrom, DateTime(2027, 1, 1));
  });
}
