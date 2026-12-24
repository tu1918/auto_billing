import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/rolling_forecast_view.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

/// 开一个现金账户作为总现金池。
Future<void> _seedPool(LedgerSession session, int cents) async {
  await ClaimAccountUseCase(session: session)
      .call(name: '零钱', type: AccountType.cash, openingBalanceCents: cents);
}

void main() {
  test('RF-00 最低值只统计所选区间，仍沿用区间前的余额变化', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 200000);
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '区间前',
      amountCents: 50000,
      expectedAt: DateTime(2026, 12, 5),
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '区间内',
      amountCents: 30000,
      expectedAt: DateTime(2026, 12, 15),
    );

    final view = session.rollingForecast(
      days: 40,
      from: DateTime(2026, 12, 10),
    );
    expect(view.from, DateTime(2026, 12, 10));
    expect(view.allInMinCents, 120000);
    expect(view.allInMinAt, DateTime(2026, 12, 15));
  });

  test('RF-01 S7 两档最低值：只算已承诺 1 万，全部计入 1/20 见底 −5000', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 12, 1, 12),
    );
    await _seedPool(session, 2000000);
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '房贷',
      amountCents: 680000,
      expectedAt: DateTime(2026, 12, 5),
      timingCertainty: TimingCertainty.fixed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '车贷',
      amountCents: 320000,
      expectedAt: DateTime(2026, 12, 10),
      timingCertainty: TimingCertainty.fixed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行',
      amountCents: 1500000,
      expectedAt: DateTime(2026, 12, 20),
    );
    await planning.addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1500000,
      expectedAt: DateTime(2026, 12, 25),
      timingCertainty: TimingCertainty.fixed,
    );

    final view = session.rollingForecast(days: 90);
    expect(view.accountTrackingEnabled, isTrue);
    expect(view.totalPoolCents, 2000000);
    expect(view.freePoolCents, 2000000);
    expect(view.committedMinCents, 1000000);
    expect(view.committedMinAt, DateTime(2026, 12, 10));
    expect(view.allInMinCents, -500000);
    expect(view.allInMinAt, DateTime(2026, 12, 20));
    expect(view.incomeMissing, isFalse);
    expect(view.conclusions, isEmpty);
    // 时钟可控：换窗口只改终点，不重放历史。
    clock.value = DateTime(2026, 12, 2, 12);
    expect(session.rollingForecast(days: 30).to, DateTime(2027, 1, 1));
  });

  test('RF-02 S8a 有总支出预算时类目预算不叠加占位', () async {
    final (session, _) = await planningSession();
    await _seedPool(session, 2000000);
    await _createTotalAndCategoryBudget(session);
    final view = session.rollingForecast(days: 30);
    // 窗口覆盖当期与下期：两期各占 8000，餐饮 1500 不叠加。
    expect(view.committedMinCents, 400000);
    expect(view.allInMinCents, 400000);
    expect(view.committedMinAt, DateTime(2026, 12, 1));
  });

  test('RF-03 S8b 无总预算时类目占位与旅行预计并存', () async {
    final (session, _) = await planningSession();
    await _seedPool(session, 2000000);
    await _createCategoryBudget(session);
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行餐饮',
      amountCents: 60000,
      expectedAt: DateTime(2026, 12, 20),
      categoryId: 'cat:expense.food',
    );
    final view = session.rollingForecast(days: 30);
    expect(view.committedMinCents, 1700000);
    expect(view.committedMinAt, DateTime(2026, 12, 1));
    expect(view.allInMinCents, 1640000);
    expect(view.allInMinAt, DateTime(2026, 12, 20));
  });

  test('RF-04 S8c 留存先付目标自己的支出：slot 内不双扣自由池', () async {
    final (session, _) = await planningSession();
    await _seedPool(session, 2000000);
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '日本旅行',
        startAt: DateTime(2026, 12, 20),
        endAt: DateTime(2027, 1, 10),
        targetCents: 2000000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
      initialSavedCents: 2000000,
    );
    final view = session.rollingForecast(days: 60);
    expect(view.freePoolCents, 0);
    expect(view.allInMinCents, 0);
    final summary = session.planView.summaryById(id)!;
    expect(summary.funding!.savedCents, 2000000);

    // 成员 25000 超出 slot：缺口 5000 落在支出当天。
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '机票酒店',
      amountCents: 2500000,
      expectedAt: DateTime(2026, 12, 20),
      planId: id,
    );
    final withMember = session.rollingForecast(days: 60);
    expect(withMember.allInMinCents, -500000);
    expect(withMember.allInMinAt, DateTime(2026, 12, 20));
    final conclusion = withMember.conclusionOf(id)!;
    expect(conclusion.status, PlanFeasibility.shortfall);
    expect(conclusion.shortfallCents, 500000);
    expect(conclusion.shortfallAt, DateTime(2026, 12, 20));
  });

  test('RF-05 已留存资金仍锁定，未安排的月留建议不自动进入资金预测', () async {
    final (session, _) = await planningSession();
    await _seedPool(session, 2000000);
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 1000000,
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.income,
      title: '年终奖专款',
      amountCents: 1000000,
      expectedAt: DateTime(2027, 1, 25),
      planId: id,
    );
    final view = session.rollingForecast(days: 90);
    // 当前自由现金池 = 20000 − 10000 = 10000；专款预期流入不误增。
    expect(view.freePoolCents, 1000000);
    expect(view.planMonthlySavingCents, 0);
    // 只有用户明确留下的一万占用资金；三万元的月留只是建议。
    expect(view.allInMinCents, 1000000);
    expect(view.allInMinAt, DateTime(2027, 1, 25));
    // 全部成员为裁量档时，只算已承诺档不动。
    expect(view.committedMinCents, 1000000);
  });

  test('RF-06 S13 冲突提示按优先级先列高优先级规划', () async {
    final (session, _) = await planningSession();
    await _seedPool(session, 2000000);
    final plans = PlanUseCase(session: session);
    final high = await plans.create(
      PlanSpec(
        title: '项目',
        startAt: DateTime(2026, 12, 20),
        endAt: DateTime(2027, 1, 20),
        priority: PlanPriority.high,
      ),
    );
    final low = await plans.create(
      PlanSpec(
        title: '换车',
        startAt: DateTime(2026, 12, 22),
        endAt: DateTime(2027, 1, 22),
        priority: PlanPriority.low,
      ),
    );
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '项目款',
      amountCents: 1500000,
      expectedAt: DateTime(2026, 12, 20),
      planId: high,
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '换车款',
      amountCents: 1200000,
      expectedAt: DateTime(2026, 12, 22),
      planId: low,
    );
    final view = session.rollingForecast(days: 90);
    expect(view.allInMinCents, -700000);
    expect(view.allInMinAt, DateTime(2026, 12, 22));
    expect(view.committedMinCents, 2000000);
    expect(view.conclusions.length, 2);
    expect(view.conclusions[0].planId, high);
    expect(view.conclusions[0].status, PlanFeasibility.conflict);
    expect(view.conclusions[1].planId, low);
    expect(view.conclusions[1].status, PlanFeasibility.conflict);
  });

  test('RF-07 有已承诺流出但没有任何已承诺流入时提示未录入收入', () async {
    final (session, _) = await planningSession();
    await _seedPool(session, 2000000);
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 5),
      timingCertainty: TimingCertainty.fixed,
    );
    expect(session.rollingForecast(days: 30).incomeMissing, isTrue);
    await planning.addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      expectedAt: DateTime(2026, 12, 15),
      timingCertainty: TimingCertainty.fixed,
    );
    expect(session.rollingForecast(days: 30).incomeMissing, isFalse);
  });

  test('RF-08 S9 关闭账户模块时标记关闭，规划数学照常', () async {
    final (session, _) = await planningSession();
    await session.setAccountTrackingEnabled(false);
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '储备',
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 300000,
    );
    final view = session.rollingForecast(days: 30);
    expect(view.accountTrackingEnabled, isFalse);
    expect(view.totalPoolCents, 0);
    final summary = session.planView.summaryById(id)!;
    expect(summary.funding!.savedCents, 300000);
  });
}

/// 总支出 8000 + 类目支出 1500（S8a）。
Future<void> _createTotalAndCategoryBudget(LedgerSession session) async {
  final usecase = BudgetUseCase(session: session);
  await usecase.create(
    direction: PlanDirection.outflow,
    period: BudgetPeriodUnit.month,
    scope: BudgetScope.total,
    allocatedCents: 800000,
    anchorDate: DateTime(2026, 11, 1),
  );
  await usecase.create(
    direction: PlanDirection.outflow,
    period: BudgetPeriodUnit.month,
    scope: BudgetScope.category,
    allocatedCents: 150000,
    categoryId: 'cat:expense.food',
    anchorDate: DateTime(2026, 11, 1),
  );
}

/// 只有类目支出 1500（S8b）。
Future<void> _createCategoryBudget(LedgerSession session) async {
  await BudgetUseCase(session: session).create(
    direction: PlanDirection.outflow,
    period: BudgetPeriodUnit.month,
    scope: BudgetScope.category,
    allocatedCents: 150000,
    categoryId: 'cat:expense.food',
    anchorDate: DateTime(2026, 11, 1),
  );
}
