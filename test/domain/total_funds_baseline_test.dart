import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/application/usecases/total_funds.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('没有账户时总资金按用户级基线 + 流水推算，并进入可支配规划', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 12, 1, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );

    // 基线之前发生的流水被基线吸收，不重复计入。
    await AddTxnUseCase(session: session).call(
      accountHint: null,
      amountCents: 9999,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 30, 12),
    );
    await SetTotalFundsBaselineUseCase(session: session)(
      amountCents: 100000,
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await AddTxnUseCase(session: session).call(
      accountHint: null,
      amountCents: 5000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 2, 12),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: null,
      amountCents: 20000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 2, 12),
    );

    expect(session.view.accounts, isEmpty);
    expect(session.view.defaultAccountFundsCents, 115000);
    expect(session.view.totalFundsCents, 115000);
    expect(session.spendingGuidance.freeFunds.cents, 115000);

    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 30000,
      expectedAt: DateTime(2026, 12, 10),
    );
    final view = session.spendingPlan(
      rangeStart: DateTime(2026, 12, 1),
      rangeEnd: DateTime(2027, 1, 1),
    );
    expect(view.anchorKind, isNotNull);
    expect(view.poolCents, 115000);
    expect(view.maxSpendableCents, 85000);
  });

  test('用户级基线 op 可以 JSON 往返', () {
    final op = TotalFundsBaselineSet(
      id: 'base-1',
      deviceId: 'dev',
      recordedAt: DateTime(2026, 12, 1, 12),
      amountCents: 100000,
      occurredOn: DateTime(2026, 12, 1),
    );
    final parsed = Op.fromJson(op.toJson());
    expect(parsed, isA<TotalFundsBaselineSet>());
    expect((parsed as TotalFundsBaselineSet).amountCents, 100000);
    expect(parsed.occurredOn, DateTime(2026, 12, 1));
  });
}
