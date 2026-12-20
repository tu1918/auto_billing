import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'dart:io';

import 'package:flowledger/domain/projection/ledger_projection.dart';
import 'package:flowledger/infra/store/sqlite_projection_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('投影按关联流水生命周期计算有效计划占用', () async {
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
    await PlanFundingUseCase(session: session).linkExistingExpense(
      nodeId: plan.id,
      txnId: txn.id,
      amountCents: 2000,
    );

    final projection = session.projection;
    expect(projection.metadata.appliedOpSeq, session.evidence.decisions.length);
    expect(projection.txnById(txn.id)?.isActive, isTrue);
    expect(projection.planById(plan.id)?.isActive, isTrue);
    expect(projection.effectivePaidCentsOf(plan.id), 2000);
    expect(session.planFunding.actualPaidByNode(plan.id), 2000);

    projection.apply(
      TxnDeleted(
        id: 'delete-test',
        deviceId: 'test',
        recordedAt: DateTime(2026, 11, 23),
        txnId: txn.id,
      ),
    );
    expect(projection.txnById(txn.id)?.isActive, isFalse);
    expect(projection.effectivePaidCentsOf(plan.id), 0);
    expect(projection.metadata.appliedOpSeq, session.evidence.decisions.length + 1);
  });

  test('会话写入后投影保持有效占用与派生层一致', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    clock.value = DateTime(2026, 11, 22, 12, 1);
    await AddTxnUseCase(session: session)(
      accountHint: '日常账户',
      amountCents: 3000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '晚饭',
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
    await PlanFundingUseCase(session: session).linkExistingExpense(
      nodeId: plan.id,
      txnId: txn.id,
      amountCents: 3000,
    );
    await DeleteTxnUseCase(session: session)(txn.id);

    expect(session.planFunding.actualPaidByNode(plan.id), 0);
    expect(session.projection.effectivePaidCentsOf(plan.id), 0);
    expect(session.projection.txnById(txn.id)?.lifecycle, ProjectionEntityStatus.deleted);
    expect(session.projection.metadata.appliedOpSeq, session.evidence.decisions.length);
  });

  test('核心投影可以 JSON 往返', () async {
    final (session, _) = await planningSession();
    final restored = LedgerStateProjection.fromJson(
      session.projection.toJson(),
    );
    expect(restored.metadata.appliedOpSeq, session.projection.metadata.appliedOpSeq);
    expect(restored.txns.length, session.projection.txns.length);
    expect(restored.plans.length, session.projection.plans.length);
    expect(restored.settlements.length, session.projection.settlements.length);
  });

  test('SQLite 投影可跨会话恢复', () async {
    final directory = await Directory.systemTemp.createTemp('flowledger-session');
    final projectionStore = SqliteProjectionStore(
      file: File('${directory.path}/projection.sqlite3'),
    );
    addTearDown(() async {
      await projectionStore.close();
      await directory.delete(recursive: true);
    });
    final (session, clock) = await planningSession(projectionStore: projectionStore);
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    clock.value = DateTime(2026, 11, 22, 12, 1);
    await AddTxnUseCase(session: session)(
      accountHint: '日常账户',
      amountCents: 1500,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '咖啡',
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
    await PlanFundingUseCase(session: session).linkExistingExpense(
      nodeId: plan.id,
      txnId: txn.id,
      amountCents: 1500,
    );
    final seq = session.projection.metadata.appliedOpSeq;

    final restored = await projectionStore.load();
    expect(restored, isNotNull);
    expect(restored!.metadata.appliedOpSeq, seq);
    expect(restored.effectivePaidCentsOf(plan.id), 1500);
  });
}
