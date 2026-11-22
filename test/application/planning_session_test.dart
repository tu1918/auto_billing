import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

final now = DateTime(2026, 11, 22, 12);

void main() {
  test('PS-01 追加未来流水后实际账本不变且计划刷新', () async {
    final (session, _) = await planningSession(now: now);
    final beforeTxns = session.view.txns.length;
    final beforeAssets = session.view.assetsCents;

    await session.run((tx) async {
      tx.append(
        (id, recordedAt) => FutureFlowAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: recordedAt,
          spec: PlannedFlowSpec(
            id: id,
            direction: PlanDirection.inflow,
            title: '奖金',
            amount: AmountPolicy.fixed(100000),
            timingCertainty: TimingCertainty.likely,
            commitment: CommitmentKind.discretionary,
            expectedAt: DateTime(2026, 12, 20),
          ),
        ),
      );
    });

    expect(session.view.txns.length, beforeTxns);
    expect(session.view.assetsCents, beforeAssets);
    expect(session.planning.flows.single.spec.title, '奖金');
    expect(
      session.forecast(now, DateTime(2027, 1, 1)).expectedIncomeCents,
      100000,
    );
  });
}
