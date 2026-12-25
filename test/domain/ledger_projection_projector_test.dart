import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/projection/ledger_projection.dart';
import 'package:flowledger/domain/projection/ledger_projection_projector.dart';

import '../support/planning_test_support.dart';

String projectionJson(LedgerStateProjection projection) =>
    jsonEncode(projection.toJson());

void main() {
  test('rebuild 与逐批 applyAll 对同一事件序列结果一致', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    clock.value = DateTime(2026, 11, 22, 12, 1);
    await AddTxnUseCase(session: session)(
      accountHint: '日常账户',
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '午饭',
    );
    final txn = session.view.txnsOf().single;
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 11, 22),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanFundingUseCase(session: session)
        .linkExistingExpense(nodeId: plan.id, txnId: txn.id, amountCents: 2000);
    await DeleteTxnUseCase(session: session)(txn.id);
    await DeleteTxnUseCase(session: session).restore(txn.id);

    final ops = session.evidence.decisions;
    LedgerProjectionProjector projector() => LedgerProjectionProjector(
      config: const DerivationConfig(),
      clock: () => clock.value,
    );
    final rebuilt = projector().rebuild(ops);
    final incremental = projector();
    final pivot = ops.length ~/ 2;
    incremental.applyAll(ops.take(pivot).toList());
    for (final op in ops.skip(pivot)) {
      incremental.apply(op);
    }
    final applied = incremental.applyAll(const []).projection;

    expect(projectionJson(rebuilt), projectionJson(applied));
    expect(projectionJson(rebuilt), projectionJson(session.projection));
    expect(rebuilt.effectivePaidCentsOf(plan.id), 2000);
    expect(rebuilt.txnById(txn.id)!.lifecycle, ProjectionEntityStatus.active);
  });

  test('合并后保留 merged 生命周期，拆分后恢复 active', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '现金',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    await AddTxnUseCase(session: session)(
      accountHint: '现金',
      amountCents: 1200,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '咖啡',
    );
    clock.value = clock.value.add(const Duration(minutes: 1));
    await AddTxnUseCase(session: session)(
      accountHint: '现金',
      amountCents: 1200,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '咖啡',
    );
    final ids = session.view.txnsOf().map((txn) => txn.id).toList();
    await ConfirmTxnMergeUseCase(session: session)(ids, keepTxnId: ids.first);

    final projector = LedgerProjectionProjector(
      config: const DerivationConfig(),
      clock: () => clock.value,
    );
    var projection = projector.rebuild(session.evidence.decisions);
    expect(
      projection.txnById(ids.last)?.lifecycle,
      ProjectionEntityStatus.merged,
    );
    expect(projection.txnById(ids.last)?.survivorTxnId, ids.first);

    await ConfirmTxnMergeUseCase(session: session).split(ids);
    projection = projector.rebuild(session.evidence.decisions);
    expect(
      projection.txnById(ids.last)?.lifecycle,
      ProjectionEntityStatus.active,
    );
  });

  test('历史结算引用已消失的流水或计划时保留非活跃占位实体', () async {
    final (session, clock) = await planningSession();
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 11, 22),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await session.run((tx) async {
      tx.append(
        (opId, now) => PlanFundingSettlementConfirmed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          settlement: PlanSettlementConfirmed(
            id: opId,
            kind: PlanSettlementKind.expensePaid,
            nodeId: plan.id,
            accountId: unassignedAccountId,
            amountCents: 3000,
            occurredOn: DateTime(2026, 11, 23),
            ledgerTxnId: 'txn:missing',
          ),
        ),
      );
    });
    final projection = LedgerProjectionProjector(
      clock: () => clock.value,
    ).rebuild(session.evidence.decisions);

    expect(projection.txnById('txn:missing'), isNotNull);
    expect(
      projection.txnById('txn:missing')?.lifecycle,
      ProjectionEntityStatus.deleted,
    );
    expect(projection.effectivePaidCentsOf(plan.id), 0);
  });

  test('未知或非核心事件只推进 appliedOpSeq，不改变核心状态', () async {
    final (session, clock) = await planningSession();
    final before = LedgerProjectionProjector(
      config: const DerivationConfig(),
      clock: () => clock.value,
    ).rebuild(session.evidence.decisions);
    final projector = LedgerProjectionProjector(
      config: const DerivationConfig(),
      clock: () => clock.value,
    );
    projector.rebuild(session.evidence.decisions);
    final batch = projector.apply(
      TxnMergeRejected(
        id: 'ignored',
        deviceId: 'test',
        recordedAt: clock.value,
        txnIds: const ['a', 'b'],
      ),
    );
    expect(before.txns.length, batch.projection.txns.length);
    expect(before.plans.length, batch.projection.plans.length);
    expect(before.metadata.appliedOpSeq + 1, batch.appliedOpSeq);
  });
}
