import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/pool_recovery.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/pool_deficit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

Future<void> _add(
  dynamic session, {
  required int cents,
  required FlowKind flow,
  required DateTime at,
}) async {
  await AddTxnUseCase(session: session).call(
    accountHint: '日常账户',
    amountCents: cents,
    flow: flow,
    direction: flow == FlowKind.income ? Direction.inflow : Direction.outflow,
    occurredAt: at,
  );
}

Future<void> _claim(dynamic session) => ClaimAccountUseCase(session: session)(
  name: '日常账户',
  type: AccountType.cash,
  openingBalanceCents: 500000,
);

void main() {
  test('PR-01 上期流出盖不住流入时给出补回金额，可分期生成补回目标', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
    );
    await _claim(session);
    await _add(
      session,
      cents: 500000,
      flow: FlowKind.income,
      at: DateTime(2026, 11, 5, 12),
    );
    await _add(
      session,
      cents: 900000,
      flow: FlowKind.expense,
      at: DateTime(2026, 11, 10, 12),
    );

    final usecase = PoolRecoveryUseCase(session: session);
    final pending = usecase.pending();
    expect(pending, isNotNull);
    expect(pending!.periodKey, '2026-11');
    expect(pending.inflowCents, 500000);
    expect(pending.outflowCents, 900000);
    expect(pending.deficitCents, 400000);

    final goalId = await usecase.arrange(
      assessment: pending,
      mode: PoolDeficitMode.installment,
    );
    expect(goalId, isNotNull);
    final policy = session.planSemantics.of(goalId!)!;
    expect(policy.usage, PlanUsage.goal);
    expect(policy.goalTargetCents, 400000);
    expect(policy.periodicSaveCents, 133334);
    expect(policy.commitment, CommitmentKind.discretionary);
    expect(
      session.planBudgetView.byId(goalId)!.title,
      contains('补回资金池'),
    );
    expect(session.planBudgetView.byId(goalId)!.amountCents, 400000);
    // 已经安排过，不再重复提示。
    expect(usecase.pending(), isNull);
  });

  test('PR-02 流入盖得住流出不提示；暂不补回只留记录也不再提示', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
    );
    await _claim(session);
    await _add(
      session,
      cents: 900000,
      flow: FlowKind.income,
      at: DateTime(2026, 11, 5, 12),
    );
    await _add(
      session,
      cents: 500000,
      flow: FlowKind.expense,
      at: DateTime(2026, 11, 10, 12),
    );
    final usecase = PoolRecoveryUseCase(session: session);
    expect(usecase.pending(), isNull);

    final (other, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
    );
    await _claim(other);
    await _add(
      other,
      cents: 300000,
      flow: FlowKind.expense,
      at: DateTime(2026, 11, 10, 12),
    );
    final otherUsecase = PoolRecoveryUseCase(session: other);
    final pending = otherUsecase.pending();
    expect(pending, isNotNull);
    expect(pending!.deficitCents, 300000);

    expect(
      await otherUsecase.arrange(
        assessment: pending,
        mode: PoolDeficitMode.dismissed,
      ),
      isNull,
    );
    expect(otherUsecase.pending(), isNull);
    expect(other.planBudgetView.nodes, isEmpty);
  });
}
