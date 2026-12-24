import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_lifecycle.dart';
import 'package:flowledger/application/usecases/plan_saving.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_saving.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('SAV-01 创建目标时的期初留存落成一条来源为「期初留存」的明细', () async {
    final (session, _) = await planningSession();
    final goalId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '换电脑',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2027, 6, 1),
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 200000,
    );

    final records = session.planSavingLedger.recordsOf(goalId);
    expect(records, hasLength(1));
    expect(records.single.deltaCents, 200000);
    expect(records.single.trigger, PlanSavingTrigger.opening);
    expect(records.single.source.kind, PlanSavingSourceKind.opening);
    expect(session.planSavingLedger.savedCentsOf(goalId), 200000);
    expect(session.planView.summaryById(goalId)!.funding!.savedCents, 200000);
  });

  test('SAV-02 手记存入与调出按明细合计，来源被记下，调出不能超过已攒', () async {
    final (session, _) = await planningSession();
    final goalId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '旅行',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2027, 6, 1),
        targetCents: 500000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 100000,
    );
    final budgetId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    final saving = PlanSavingUseCase(session: session);

    await saving.record(
      goalId: goalId,
      deltaCents: 50000,
      occurredOn: DateTime(2026, 12, 5),
      source: PlanSavingSource(PlanSavingSourceKind.budget, refId: budgetId),
      note: '本月预算结余',
    );
    await saving.record(
      goalId: goalId,
      deltaCents: -30000,
      occurredOn: DateTime(2026, 12, 8),
      note: '临时调出',
    );

    final records = session.planSavingLedger.recordsOf(goalId);
    expect(records, hasLength(3));
    expect(session.planSavingLedger.savedCentsOf(goalId), 120000);
    expect(records[1].source.kind, PlanSavingSourceKind.budget);
    expect(records[1].source.refId, budgetId);
    expect(records[1].note, '本月预算结余');
    expect(records[2].deltaCents, -30000);
    expect(session.planView.summaryById(goalId)!.funding!.savedCents, 120000);

    await expectLater(
      saving.record(
        goalId: goalId,
        deltaCents: -999999,
        occurredOn: DateTime(2026, 12, 9),
      ),
      throwsArgumentError,
    );
    await expectLater(
      saving.record(
        goalId: goalId,
        deltaCents: 1000,
        occurredOn: DateTime(2026, 12, 9),
        source: const PlanSavingSource(
          PlanSavingSourceKind.budget,
          refId: '不存在',
        ),
      ),
      throwsArgumentError,
    );
  });

  test('SAV-03 语义上的期初留存读成一条 opening 明细，不重复计入', () async {
    final (session, _) = await planningSession();
    final nodeId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '旧目标',
        direction: PlanBudgetDirection.inflow,
        amountCents: 800000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2027, 6, 1),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: nodeId,
        usage: PlanUsage.goal,
        initialSavedCents: 50000,
      ),
    );

    final records = session.planSavingLedger.recordsOf(nodeId);
    expect(records, hasLength(1));
    expect(records.single.trigger, PlanSavingTrigger.opening);
    expect(records.single.deltaCents, 50000);
    expect(session.planSavingLedger.savedCentsOf(nodeId), 50000);

    await PlanSavingUseCase(session: session).record(
      goalId: nodeId,
      deltaCents: 10000,
      occurredOn: DateTime(2026, 12, 3),
    );
    expect(session.planSavingLedger.savedCentsOf(nodeId), 60000);
  });

  test('SAV-04 留存事件带来源与触发方式时 JSON 往返不丢失', () {
    final op = PlanSavedAdjusted(
      id: 'saving-1',
      deviceId: 'dev',
      recordedAt: DateTime(2026, 12, 5, 10),
      planId: 'goal-1',
      deltaCents: 50000,
      note: '预算结余',
      source: const PlanSavingSource(
        PlanSavingSourceKind.budget,
        refId: 'budget-1',
      ),
      trigger: PlanSavingTrigger.auto,
      occurredOn: DateTime(2026, 12, 4),
      ledgerTxnId: 'txn-1',
    );
    final restored = PlanSavedAdjusted.fromJson(op.toJson());
    expect(restored.deltaCents, 50000);
    expect(restored.source.kind, PlanSavingSourceKind.budget);
    expect(restored.source.refId, 'budget-1');
    expect(restored.trigger, PlanSavingTrigger.auto);
    expect(restored.occurredOn, DateTime(2026, 12, 4));
    expect(restored.ledgerTxnId, 'txn-1');
    expect(restored.note, '预算结余');
  });

  test('SAV-05 攒一笔从支出计划预算里占用并记入攒钱计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '随手攒',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    final budgetId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 15),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    final saving = PlanSavingUseCase(session: session);

    await saving.depositFromBudget(
      goalId: goalId,
      sourceNodeId: budgetId,
      amountCents: 80000,
    );

    expect(session.planSavingLedger.savedCentsOf(goalId), 80000);
    final record = session.planSavingLedger.recordsOf(goalId).single;
    expect(record.source.kind, PlanSavingSourceKind.budget);
    expect(record.source.refId, budgetId);
    expect(record.trigger, PlanSavingTrigger.manual);
    // 来源计划的预算被直接消耗掉这笔金额。
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 220000);
    expect(session.planBudgetView.ownAmountAt(budgetId), 220000);

    await expectLater(
      saving.depositFromBudget(
        goalId: goalId,
        sourceNodeId: budgetId,
        amountCents: 220001,
      ),
      throwsArgumentError,
    );
    expect(session.planSavingLedger.savedCentsOf(goalId), 80000);
  });

  test('SAV-06 每月自动攒按月份占用来源预算，同一月份不重复', () async {
    final (session, clock) = await planningSession(now: DateTime(2026, 12, 15));
    final budgetId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2027, 6, 30),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '旅行基金',
      mode: SavingPlanCreateMode.goal,
      startAt: DateTime(2026, 12, 15),
      endAt: DateTime(2027, 6, 15),
      targetCents: 180000,
      monthlyCents: 25000,
      autoSave: true,
      sourceBudgets: {budgetId: 25000},
      initialSavedCents: 30000,
    );
    final saving = PlanSavingUseCase(session: session);

    expect(await saving.autoSaveDue(goalId: goalId), 1);
    expect(session.planSavingLedger.savedCentsOf(goalId), 55000);
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 275000);
    expect(await saving.autoSaveDue(goalId: goalId), 0);

    // 到下一月再打开：自动再攒一笔，并从来源预算里继续占用。
    clock.value = DateTime(2027, 1, 20);
    expect(await saving.autoSaveDue(goalId: goalId), 1);
    expect(session.planSavingLedger.savedCentsOf(goalId), 80000);
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 250000);
    final autoRecords = session.planSavingLedger
        .recordsOf(goalId)
        .where((record) => record.trigger == PlanSavingTrigger.auto)
        .toList();
    expect(autoRecords, hasLength(2));
  });
  test('SAV-07 删除攒钱计划：占用的预算释放回来源计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final budgetId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '随手攒',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    final saving = PlanSavingUseCase(session: session);
    await saving.depositFromBudget(
      goalId: goalId,
      sourceNodeId: budgetId,
      amountCents: 80000,
    );
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 220000);
    expect(session.planBudgetView.ownAmountAt(budgetId), 220000);

    await PlanLifecycleUseCase(session: session).delete(goalId);

    expect(session.planBudgetView.byId(goalId), isNull);
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 300000);
    expect(session.planBudgetView.ownAmountAt(budgetId), 300000);
  });

  test('SAV-08 删除攒钱计划：来源计划还在的释放回预算，已经结束的原地释放', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    Future<String> makeBudget(String title, int cents) async =>
        (await PlanBudgetUseCase(session: session).create(
          CreatePlanBudget(
            title: title,
            direction: PlanBudgetDirection.outflow,
            amountCents: cents,
            period: PlanBudgetPeriod(
              start: DateTime(2026, 12, 1),
              end: DateTime(2026, 12, 31),
            ),
            projection: const PlanBudgetStraightLineProjection(),
          ),
        )).id;
    final activeId = await makeBudget('还在的预算', 300000);
    final endedId = await makeBudget('结束的预算', 200000);
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '旅行基金',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    final saving = PlanSavingUseCase(session: session);
    await saving.depositFromBudget(
      goalId: goalId,
      sourceNodeId: activeId,
      amountCents: 50000,
    );
    await saving.depositFromBudget(
      goalId: goalId,
      sourceNodeId: endedId,
      amountCents: 60000,
    );
    await PlanBudgetUseCase(session: session)
        .seal(SealPlanBudget(nodeId: endedId, effectiveOn: session.now));

    await PlanLifecycleUseCase(session: session).delete(goalId);

    expect(session.planBudgetView.byId(goalId), isNull);
    // 还在的来源计划拿回被占用的额度。
    expect(session.planBudgetView.byId(activeId)!.amountCents, 300000);
    expect(session.planBudgetView.ownAmountAt(activeId), 300000);
    // 已经结束的来源计划原地释放：预算不动，金额留在资金池。
    expect(session.planBudgetView.byId(endedId)!.amountCents, 140000);
    expect(session.planBudgetView.ownAmountAt(endedId), 140000);
  });

  test('SAV-09 攒一笔生成不计收支、不动余额的调拨流水', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '旅行基金',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    await PlanSavingUseCase(session: session).deposit(
      goalId: goalId,
      amountCents: 30000,
      accountId: accountId,
    );

    expect(session.planSavingLedger.savedCentsOf(goalId), 30000);
    final txn = session.view.txnsOf().single;
    expect(txn.flow, FlowKind.transfer);
    expect(txn.affectsBalance, isFalse);
    expect(txn.accountId, accountId);
    expect(txn.description, contains('旅行基金'));
    expect(txn.countsAsIncome, isFalse);
    expect(txn.countsAsExpense, isFalse);
    expect(session.view.txnsOf().where((t) => t.countsAsIncome), isEmpty);
    expect(session.view.txnsOf().where((t) => t.countsAsExpense), isEmpty);
    expect(session.view.balancesCents[accountId], 100000);
    final record = session.planSavingLedger.recordsOf(goalId).single;
    expect(record.ledgerTxnId, txn.id);
  });

  test('SAV-10 收入流水可以记入攒钱计划，流水删除后已攒回退', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '旅行基金',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 50000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 10, 9),
      counterparty: '工资',
    );
    final income = session.view.txnsOf().single;
    final saving = PlanSavingUseCase(session: session);

    await saving.linkExistingTxn(goalId: goalId, txnId: income.id);
    expect(session.planSavingLedger.savedCentsOf(goalId), 50000);
    final record = session.planSavingLedger.recordsOf(goalId).single;
    expect(record.ledgerTxnId, income.id);
    expect(record.source.kind, PlanSavingSourceKind.incomeOccurrence);
    await expectLater(
      saving.linkExistingTxn(goalId: goalId, txnId: income.id),
      throwsArgumentError,
    );

    await DeleteTxnUseCase(session: session)(income.id);
    expect(session.planSavingLedger.savedCentsOf(goalId), 0);
  });
}
