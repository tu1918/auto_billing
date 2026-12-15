import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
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
  int windowDays = 0,
  DateTime? endDate,
  PlanKind kind = PlanKind.expense,
  String? advanceId,
  int? principalCents,
}) => RecurringRuleVersion(
  effectiveFrom: effectiveFrom,
  kind: kind,
  title: '房租',
  amount: AmountPolicy.fixed(cents),
  recurrence: recurrence,
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
  windowDays: windowDays,
  endDate: endDate,
  advanceId: advanceId,
  principalCents: principalCents,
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
            kind: PlanKind.income,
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

  test('PD-03b 撤销跳过不会补回已经删除的期次', () {
    final view = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'flow:report',
          deviceId: 'dev',
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: 'flow:report',
            kind: PlanKind.income,
            title: '报销',
            amount: AmountPolicy.fixed(80000),
            timingCertainty: TimingCertainty.fixed,
            commitment: CommitmentKind.committed,
            expectedAt: DateTime(2026, 11, 20),
          ),
        ),
        FutureFlowSkipped(
          id: 'skip:report',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'flow:report',
        ),
        FutureFlowDeleted(
          id: 'delete:report',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'flow:report',
        ),
        FutureFlowSkipUndone(
          id: 'undo:report',
          deviceId: 'dev',
          recordedAt: now,
          futureFlowId: 'flow:report',
        ),
      ]),
      now: now,
    );

    expect(view.flows.where((flow) => flow.spec.id == 'flow:report'), isEmpty);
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

  test('PD-06 浮动天数的期次带整段范围，身份仍是首日', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:salary',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:salary',
          version: rentVersion(DateTime(2026, 12, 10), 1000000, windowDays: 5),
        ),
      ]),
      now: now,
    );
    final occurrence = view.flows.firstWhere(
      (flow) =>
          flow.spec.occurrenceKey ==
          recurringOccurrenceKey('rule:salary', DateTime(2026, 12, 10)),
    );
    expect(
      occurrence.spec.occurrenceKey,
      recurringOccurrenceKey('rule:salary', DateTime(2026, 12, 10)),
    );
    expect(occurrence.spec.expectedAt, DateTime(2026, 12, 10));
    // 首日 0 点到首日 + 5 + 1 天 0 点，左闭右开。
    expect(occurrence.spec.expectedWindow!.from, DateTime(2026, 12, 10));
    expect(occurrence.spec.expectedWindow!.to, DateTime(2026, 12, 16));
  });

  test('PD-07 到期与待确认按自然日拆分', () {
    PlannedFlowSpec pointSpec(DateTime expectedAt) => PlannedFlowSpec(
      id: 'flow:rent',
      kind: PlanKind.expense,
      title: '房租',
      amount: AmountPolicy.fixed(500000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
      expectedAt: expectedAt,
    );

    // 今天早于首日：计划中。
    final before = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'flow:rent',
          deviceId: 'dev',
          recordedAt: now,
          spec: pointSpec(DateTime(2026, 12, 5)),
        ),
      ]),
      now: DateTime(2026, 12, 4, 23),
    );
    expect(before.flows.single.state, FutureFlowState.planned);

    // 首日到末日之间：到期。点时间的期次当天到期。
    final onDay = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'flow:rent',
          deviceId: 'dev',
          recordedAt: now,
          spec: pointSpec(DateTime(2026, 12, 5)),
        ),
      ]),
      now: DateTime(2026, 12, 5, 12),
    );
    expect(onDay.flows.single.state, FutureFlowState.due);

    // 末日已过仍未结清：待确认。
    final after = derivePlanning(
      fold([
        FutureFlowAdded(
          id: 'flow:rent',
          deviceId: 'dev',
          recordedAt: now,
          spec: pointSpec(DateTime(2026, 12, 5)),
        ),
      ]),
      now: DateTime(2026, 12, 7),
    );
    expect(after.flows.single.state, FutureFlowState.overdue);

    // 浮动范围：首日 + 5 天内都算到期，过后是待确认。
    expect(
      derivePlanning(
            fold([
              RecurringRuleCreated(
                id: 'rule:salary',
                deviceId: 'dev',
                recordedAt: now,
                ruleId: 'rule:salary',
                version: rentVersion(
                  DateTime(2026, 12, 10),
                  1000000,
                  windowDays: 5,
                ),
              ),
            ]),
            now: DateTime(2026, 12, 15),
          ).flows
          .firstWhere(
            (flow) =>
                flow.spec.occurrenceKey ==
                recurringOccurrenceKey('rule:salary', DateTime(2026, 12, 10)),
          )
          .state,
      FutureFlowState.due,
    );
    expect(
      derivePlanning(
            fold([
              RecurringRuleCreated(
                id: 'rule:salary',
                deviceId: 'dev',
                recordedAt: now,
                ruleId: 'rule:salary',
                version: rentVersion(
                  DateTime(2026, 12, 10),
                  1000000,
                  windowDays: 5,
                ),
              ),
            ]),
            now: DateTime(2026, 12, 16),
          ).flows
          .firstWhere(
            (flow) =>
                flow.spec.occurrenceKey ==
                recurringOccurrenceKey('rule:salary', DateTime(2026, 12, 10)),
          )
          .state,
      FutureFlowState.overdue,
    );
  });

  test('PD-09 欠条结清后，未结清的期次派生为已取消', () {
    List<FutureFlowState> repayStates(int repaidCents) => derivePlanning(
      fold([
        Borrowed(
          id: 'borrow:mortgage',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountId: null,
          toAccountId: null,
          amountCents: 2000000,
          reason: '借入',
          advanceKind: AdvanceKind.debt,
          externalParty: '银行',
        ),
        RecurringRuleCreated(
          id: 'rule:repay',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:repay',
          version: rentVersion(
            DateTime(2026, 12, 15),
            680000,
            kind: PlanKind.payable,
            advanceId: 'borrow:mortgage',
            principalCents: 380000,
          ),
        ),
        if (repaidCents > 0)
          BorrowRepaid(
            id: 'repay:1',
            deviceId: 'dev',
            recordedAt: now,
            borrowId: 'borrow:mortgage',
            amountCents: repaidCents,
          ),
      ]),
      now: now,
    ).flows.map((flow) => flow.state).toSet().toList();

    // 欠条还有未结金额：期次照常排期。
    expect(repayStates(380000), isNot(contains(FutureFlowState.cancelled)));
    // 欠条一次性提前还清：剩余未结清的期次全部取消。
    expect(repayStates(2000000), [FutureFlowState.cancelled]);
  });

  test('PD-10 欠条摘要：未结期次数、下一期、合计与本金', () {
    final view = derivePlanning(
      fold([
        Borrowed(
          id: 'borrow:mortgage',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountId: null,
          toAccountId: null,
          amountCents: 62000000,
          reason: '房贷',
          advanceKind: AdvanceKind.debt,
          externalParty: '银行',
        ),
        RecurringRuleCreated(
          id: 'rule:repay',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:repay',
          version: rentVersion(
            DateTime(2026, 12, 15),
            680000,
            kind: PlanKind.payable,
            advanceId: 'borrow:mortgage',
            principalCents: 380000,
          ),
        ),
      ]),
      now: now,
    );
    final borrow = view.flows.isEmpty
        ? null
        : Borrow(
            id: 'borrow:mortgage',
            fromAccountId: null,
            toAccountId: null,
            amountCents: 62000000,
            borrowedAt: now,
            dueAt: DateTime(2051, 12, 15),
            reason: '房贷',
            repaidCents: 0,
          );
    final summary = view.borrowPlanSummary(
      'borrow:mortgage',
      borrows: [?borrow],
    );
    expect(summary, isNotNull);
    expect(summary!.openCount, greaterThan(0));
    expect(summary.nextFirstDay, DateTime(2026, 12, 15));
    final monthly = 680000;
    expect(summary.remainingCents, summary.openCount * monthly);
    expect(summary.principalCents, summary.openCount * 380000);
    expect(summary.borrowOutstandingCents, 62000000);
    expect(summary.inconsistent, isTrue);
  });

  test('PD-08 endDate 含当天：落在结束日的期次也生成', () {
    final view = derivePlanning(
      fold([
        RecurringRuleCreated(
          id: 'rule:rent',
          deviceId: 'dev',
          recordedAt: now,
          ruleId: 'rule:rent',
          version: rentVersion(
            DateTime(2026, 10, 5),
            500000,
            endDate: DateTime(2026, 12, 5),
          ),
        ),
      ]),
      now: now,
    );
    expect(view.flows.map((flow) => flow.spec.expectedAt), [
      DateTime(2026, 10, 5),
      DateTime(2026, 11, 5),
      DateTime(2026, 12, 5),
    ]);
  });
}
