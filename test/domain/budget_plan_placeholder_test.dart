import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';

import '../support/planning_test_support.dart';

DateTime get _dec1 => DateTime(2026, 12, 1);

Future<LedgerSession> _poolSession() async {
  final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
  await ClaimAccountUseCase(session: session)(
    name: '零钱',
    type: AccountType.cash,
    openingBalanceCents: 1000000,
  );
  return session;
}

Future<String> _budget({
  required LedgerSession session,
  required String title,
  required PlanBudgetDirection direction,
  required int amountCents,
  String? categoryId,
  DateTime? end,
}) async {
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: title,
      direction: direction,
      amountCents: amountCents,
      period: PlanBudgetPeriod(start: _dec1, end: end ?? DateTime(2026, 12, 31)),
      projection: const PlanBudgetStraightLineProjection(),
    ),
  );
  await PlanSemanticsUseCase(session: session).configure(
    ConfigurePlanSemantics(
      nodeId: ref.id,
      usage: PlanUsage.budget,
      categoryId: categoryId,
    ),
  );
  return ref.id;
}

Future<String> _recurring({
  required LedgerSession session,
  required String title,
  required PlanBudgetDirection direction,
  required int amountCents,
  String? categoryId,
  int maxOccurrences = 3,
}) async {
  final recurrence = PlanRecurrenceUseCase(session: session);
  final ruleId = await recurrence.create(
    CreatePlanRecurrence(
      title: title,
      direction: direction,
      amountCents: amountCents,
      unit: PlanRecurrenceUnit.month,
      anchorDate: _dec1,
      maxOccurrences: maxOccurrences,
      placement: PlanRecurrencePlacement.onStartDay,
      defaults: PlanRecurrenceDefaults(
        categoryId: categoryId,
        usage: PlanUsage.detail,
      ),
    ),
  );
  await recurrence.materialize(
    MaterializePlanRecurrence(ruleId: ruleId, throughDay: DateTime(2027, 2, 1)),
  );
  return ruleId;
}

void main() {
  test('BP-01 周期支出期次是预算内的占位：当期进已承诺，曲线不重复扣', () async {
    final session = await _poolSession();
    await _budget(
      session: session,
      title: '生活费',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
    );
    await _recurring(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );

    final envelope = session.budgetNow.envelopes.single;
    // 只算落在 12 月预算周期里的那一期。
    expect(envelope.committedCents, 50000);
    expect(envelope.forecastCents, 0);
    expect(envelope.freeAfterCommittedCents, 250000);

    final plan = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: DateTime(2027, 1, 1),
    );
    // 12 月房租在预算 3000 里（预算占位 2500 + 房租期次 500），
    // 1、2 月房租没有预算，各自作为未来支出：合计 4000。
    expect(plan.maxSpendableCents, 600000);
    expect(plan.hardOutflowCents, 400000);
  });

  test('BP-02 周期收入期次算进收入预算的已承诺', () async {
    final session = await _poolSession();
    await _budget(
      session: session,
      title: '工资预算',
      direction: PlanBudgetDirection.inflow,
      amountCents: 200000,
    );
    await _recurring(
      session: session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 150000,
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.committedCents, 150000);
    expect(envelope.forecastCents, 0);
    expect(envelope.freeAfterCommittedCents, 50000);

    final plan = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: DateTime(2027, 1, 1),
    );
    expect(plan.inflowCents, 450000);
  });

  test('BP-03 类目预算只收自己与子类目的占位，总计预算收全部', () async {
    final session = await _poolSession();
    await _budget(
      session: session,
      title: '吃饭',
      direction: PlanBudgetDirection.outflow,
      amountCents: 200000,
      categoryId: 'cat:expense.food',
    );
    // 子类目占位算进父类目预算。
    await _recurring(
      session: session,
      title: '午餐',
      direction: PlanBudgetDirection.outflow,
      amountCents: 30000,
      categoryId: 'cat:expense.food.lunch',
    );
    // 不同类目的占位不进这份预算。
    await _recurring(
      session: session,
      title: '地铁',
      direction: PlanBudgetDirection.outflow,
      amountCents: 20000,
      categoryId: 'cat:expense.transport.transit',
    );

    expect(session.budgetNow.envelopes.single.committedCents, 30000);

    final total = await _poolSession();
    await _budget(
      session: total,
      title: '总预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 200000,
    );
    await _recurring(
      session: total,
      title: '地铁',
      direction: PlanBudgetDirection.outflow,
      amountCents: 20000,
      categoryId: 'cat:expense.transport.transit',
    );
    expect(total.budgetNow.envelopes.single.committedCents, 20000);
  });

  test('BP-04 已经封存的占位不再算进预算', () async {
    final session = await _poolSession();
    await _budget(
      session: session,
      title: '生活费',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
    );
    final ruleId = await _recurring(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );
    final occurrence = session.planRecurrences.occurrencesOf(ruleId).first;
    await PlanBudgetUseCase(session: session).sealTree(
      SealPlanBudget(nodeId: occurrence.nodeId, effectiveOn: _dec1),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.committedCents, 0);
    expect(envelope.freeAfterCommittedCents, 300000);
  });

  test('BP-05 预算自己的明细照旧算承诺，曲线不重复扣', () async {
    final session = await _poolSession();
    final ref = await PlanBudgetUseCase(session: session).createTree(
      CreatePlanBudgetTree(
        root: CreatePlanBudget(
          title: '生活费',
          direction: PlanBudgetDirection.outflow,
          amountCents: 300000,
          ownAmountCents: 240000,
          period: PlanBudgetPeriod(
            start: _dec1,
            end: DateTime(2026, 12, 31),
          ),
          projection: const PlanBudgetStraightLineProjection(),
        ),
        children: [
          CreatePlanBudget(
            title: '机票',
            direction: PlanBudgetDirection.outflow,
            amountCents: 60000,
            period: PlanBudgetPeriod(
              start: DateTime(2026, 12, 8),
              end: DateTime(2026, 12, 8),
            ),
            projection: PlanBudgetByDayProjection(
              entries: [
                PlanBudgetAmountOnDay(
                  day: DateTime(2026, 12, 8),
                  amountCents: 60000,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final semantics = PlanSemanticsUseCase(session: session);
    await semantics.configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.budget),
    );
    for (final child in session.planBudgetView.childrenOf(ref.id)) {
      await semantics.configure(
        ConfigurePlanSemantics(nodeId: child.id, usage: PlanUsage.detail),
      );
    }

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.committedCents, 60000);

    final plan = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: DateTime(2027, 1, 1),
    );
    // 明细 600 已经算在预算 3000 里，不额外再扣一次。
    expect(plan.maxSpendableCents, 700000);
  });
}
