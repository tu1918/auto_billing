import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/time_window.dart';

void main() {
  test('PM-01 未来流水规格完整往返', () {
    final flow = PlannedFlowSpec(
      id: 'plan:rent:2026-12',
      direction: PlanDirection.outflow,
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
          direction: PlanDirection.outflow,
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
}
