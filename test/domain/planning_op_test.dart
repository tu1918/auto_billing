import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

final at = DateTime(2026, 11, 22, 12);

void main() {
  test('PO-01 周期创建与修订可往返', () {
    final version = RecurringRuleVersion(
      effectiveFrom: DateTime(2026, 12, 1),
      kind: PlanKind.expense,
      title: '房租',
      amount: AmountPolicy.fixed(500000),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
    );
    final op = RecurringRuleCreated(
      id: 'op:rule',
      deviceId: 'dev',
      recordedAt: at,
      ruleId: 'rule:rent',
      version: version,
    );
    final decoded = Op.fromJson(
      jsonDecode(jsonEncode(op.toJson())) as Map<String, Object?>,
    );
    expect(decoded, isA<RecurringRuleCreated>());
    expect((decoded as RecurringRuleCreated).version.title, '房租');
  });

  test('PO-02 未来流水与结算关联可往返', () {
    final spec = PlannedFlowSpec(
      id: 'plan:rent',
      kind: PlanKind.expense,
      title: '房租',
      amount: AmountPolicy.range(
        expectedCents: 500000,
        minCents: 480000,
        maxCents: 520000,
      ),
      timingCertainty: TimingCertainty.likely,
      commitment: CommitmentKind.committed,
      expectedAt: DateTime(2026, 12, 5),
    );
    final flow = FutureFlowAdded(
      id: 'op:flow',
      deviceId: 'dev',
      recordedAt: at,
      spec: spec,
    );
    expect(Op.fromJson(flow.toJson()), isA<FutureFlowAdded>());

    final link = FutureFlowSettlementLinked(
      id: 'op:link',
      deviceId: 'dev',
      recordedAt: at,
      futureFlowId: spec.id,
      txnId: 'txn:r1:0',
      amountCents: 500000,
    );
    expect(
      (Op.fromJson(link.toJson()) as FutureFlowSettlementLinked).amountCents,
      500000,
    );

    final deleted = FutureFlowDeleted(
      id: 'op:delete',
      deviceId: 'dev',
      recordedAt: at,
      futureFlowId: spec.id,
    );
    expect(
      (Op.fromJson(deleted.toJson()) as FutureFlowDeleted).futureFlowId,
      spec.id,
    );
  });
}
