import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/time_window.dart';

void main() {
  test('PM-01 未来流水规格完整往返', () {
    final flow = PlannedFlowSpec(
      id: 'plan:rent:2026-12',
      kind: PlanKind.expense,
      title: '房租',
      amount: AmountPolicy.fixed(500000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
      categoryId: 'cat:expense.housing',
      accountId: 'acct:招商银行',
      counterparty: '房东',
      expectedAt: null,
      expectedWindow: TimeWindow(DateTime(2026, 12, 5), DateTime(2026, 12, 6)),
    );
    final decoded = PlannedFlowSpec.fromJson(
      jsonDecode(jsonEncode(flow.toJson())) as Map<String, Object?>,
    );
    expect(decoded.id, flow.id);
    expect(decoded.amount.expectedCents, 500000);
    expect(decoded.expectedWindow!.from, DateTime(2026, 12, 5));
    expect(decoded.expectedWindow!.to, DateTime(2026, 12, 6));
  });

  test('PM-02 周期版本与工具方法', () {
    final rule = RecurringRule(
      id: 'rule:rent',
      anchorDate: DateTime(2026, 11, 5),
      versions: [
        RecurringRuleVersion(
          effectiveFrom: DateTime(2026, 11, 1),
          kind: PlanKind.expense,
          title: '房租',
          amount: AmountPolicy.fixed(500000),
          recurrence: const RecurrenceSpec(
            interval: 1,
            unit: RecurrenceUnit.month,
          ),
          timingCertainty: TimingCertainty.fixed,
          commitment: CommitmentKind.committed,
        ),
      ],
    );
    expect(rule.versionAt(DateTime(2026, 12, 10)).title, '房租');
  });

  test('PM-03 金额区间必须包住期望金额', () {
    expect(
      () => AmountPolicy.range(expectedCents: 5, minCents: 10, maxCents: 20),
      throwsArgumentError,
    );
  });

  test('PM-04 旧 JSON 缺少金额确定性时按区间恢复', () {
    final policy = AmountPolicy.fromJson({
      'expectedCents': 500000,
      'minCents': 480000,
      'maxCents': 520000,
    });
    expect(policy.certainty, AmountCertainty.range);
  });

  test('PM-05 转移计划往返并写两个账户', () {
    final spec = PlannedFlowSpec(
      id: 'plan:invest',
      kind: PlanKind.transfer,
      title: '定投',
      fromAccountId: 'acct:零钱',
      toAccountId: 'acct:基金',
      amount: AmountPolicy.fixed(200000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
      expectedAt: DateTime(2026, 12, 12),
    );
    expect(spec.direction, isNull);
    final json = spec.toJson();
    expect(json['direction'], isNull, reason: '转移没有方向，不为旧版本写出');
    final decoded = PlannedFlowSpec.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(decoded.kind, PlanKind.transfer);
    expect(decoded.fromAccountId, 'acct:零钱');
    expect(decoded.toAccountId, 'acct:基金');
  });

  test('PM-06 旧 JSON 只有方向时按方向恢复类型', () {
    final decoded = PlannedFlowSpec.fromJson({
      'id': 'plan:rent',
      'direction': 'outflow',
      'title': '房租',
      'amount': {'expectedCents': 500000},
      'timingCertainty': 'fixed',
      'commitment': 'committed',
    });
    expect(decoded.kind, PlanKind.expense);
    expect(decoded.direction, PlanDirection.outflow);
  });

  test('PM-07 应收应付必须挂欠条，收支类不能挂，转移两端不同', () {
    expect(
      () => PlannedFlowSpec(
        id: 'plan:mortgage',
        kind: PlanKind.payable,
        title: '房贷',
        amount: AmountPolicy.fixed(680000),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
      ),
      throwsA(isA<AssertionError>()),
      reason: '应收应付必须挂欠条',
    );
    // 每期本金不超过期次金额由用例层校验（const 断言读不到金额字段）。
    expect(
      PlannedFlowSpec(
        id: 'plan:mortgage',
        kind: PlanKind.payable,
        title: '房贷',
        advanceId: 'borrow:mortgage',
        principalCents: 380000,
        amount: AmountPolicy.fixed(680000),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
      ).principalOf(680000),
      380000,
    );
    expect(
      () => PlannedFlowSpec(
        id: 'plan:rent',
        kind: PlanKind.expense,
        title: '房租',
        advanceId: 'borrow:rent',
        amount: AmountPolicy.fixed(500000),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
      ),
      throwsA(isA<AssertionError>()),
      reason: '收支类不能挂欠条',
    );
    expect(
      () => PlannedFlowSpec(
        id: 'plan:invest',
        kind: PlanKind.transfer,
        title: '定投',
        fromAccountId: 'acct:零钱',
        toAccountId: 'acct:零钱',
        amount: AmountPolicy.fixed(200000),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
      ),
      throwsA(isA<AssertionError>()),
      reason: '转出与转入账户不能相同',
    );
  });

  test('PM-09 浮动天数往返，旧数据默认 0', () {
    final version = RecurringRuleVersion(
      effectiveFrom: DateTime(2026, 12, 10),
      kind: PlanKind.income,
      title: '工资',
      amount: AmountPolicy.fixed(1000000),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      timingCertainty: TimingCertainty.likely,
      commitment: CommitmentKind.committed,
      windowDays: 5,
    );
    final json = version.toJson();
    expect(json['windowDays'], 5);
    final decoded = RecurringRuleVersion.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(decoded.windowDays, 5);
    // 旧数据没有 windowDays：默认 0，行为不变。
    expect(
      RecurringRuleVersion.fromJson({
        'effectiveFrom': '2026-12-01T00:00:00.000',
        'direction': 'outflow',
        'title': '房租',
        'amount': {'expectedCents': 500000},
        'recurrence': {'interval': 1, 'unit': 'month'},
        'timingCertainty': 'fixed',
        'commitment': 'committed',
      }).windowDays,
      0,
    );
  });

  test('PM-08 每期本金用于拆分归还与利息', () {
    final spec = PlannedFlowSpec(
      id: 'plan:mortgage',
      kind: PlanKind.payable,
      title: '房贷',
      advanceId: 'borrow:mortgage',
      principalCents: 380000,
      amount: AmountPolicy.fixed(680000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
    );
    expect(spec.principalOf(680000), 380000);
    expect(spec.direction, PlanDirection.outflow);

    final freeOfInterest = PlannedFlowSpec(
      id: 'plan:friend',
      kind: PlanKind.receivable,
      title: '朋友还我',
      advanceId: 'borrow:friend',
      amount: AmountPolicy.fixed(500000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
    );
    expect(freeOfInterest.principalOf(500000), 500000);
  });
}
