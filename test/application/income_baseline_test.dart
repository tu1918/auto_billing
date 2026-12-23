import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/income_leverage.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('BL-01 设了基准金额后，规划曲线按基准而不是目标金额计算收入', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    final id = await createUnifiedIncomePlan(
      session: session,
      title: '月度工资',
      amountCents: 2000000,
      day: DateTime(2027, 1, 10),
      baselineCents: 1200000,
    );

    expect(session.planSemantics.of(id)?.baselineCents, 1200000);
    // 计划金额（目标）不变。
    expect(session.planBudgetView.byId(id)?.amountCents, 2000000);

    final view = session.spendingPlan(
      rangeStart: DateTime(2026, 12, 15),
      rangeEnd: DateTime(2026, 12, 15).add(const Duration(days: 400)),
    );
    expect(view.expectedIncomeCents, 1200000);
  });

  test('BL-02 部分入账后只按基准的剩余部分参与规划', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
    );
    await createUnifiedIncomePlan(
      session: session,
      title: '月度工资',
      amountCents: 2000000,
      day: DateTime(2027, 1, 10),
      baselineCents: 1200000,
    );
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 0,
    );
    final account = session.view.accounts.first;
    // 到账 500 元：目标剩余 19500，基准剩余 7000。
    await PlanFundingUseCase(session: session).confirmIncomeReceived(
      ConfirmPlanIncomeReceived(
        nodeId: session.planBudgetView.nodes.first.id,
        accountId: account.id,
        amountCents: 50000,
        occurredOn: DateTime(2026, 12, 20),
      ),
    );

    final view = session.spendingPlan(
      rangeStart: DateTime(2026, 12, 15),
      rangeEnd: DateTime(2026, 12, 15).add(const Duration(days: 400)),
    );
    expect(view.expectedIncomeCents, 1150000);
  });

  test('BL-03 收入负债比的预期收入基数取基准之和', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    await createUnifiedIncomePlan(
      session: session,
      title: '年终奖',
      amountCents: 2000000,
      day: DateTime(2027, 1, 10),
      baselineCents: 600000,
    );

    final check = checkBudgetIncomeLeverage(
      session: session,
      addedFloorCents: 500000,
    );
    expect(check.expectedIncomeCents, 600000);
    expect(check.gapCents, 500000);
    expect(check.exceeded, isTrue);
  });

  test('BL-04 基准金额只允许设在收入计划明细上，且不能高于计划金额', () async {
    final (session, _) = await planningSession();
    final expenseId = (await PlanBudgetUseCase(session: session).create(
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
    await expectLater(
      PlanSemanticsUseCase(session: session).configure(
        ConfigurePlanSemantics(
          nodeId: expenseId,
          commitment: CommitmentKind.committed,
          usage: PlanUsage.detail,
          baselineCents: 10000,
        ),
      ),
      throwsArgumentError,
    );

    final incomeId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '兼职',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 1),
        ),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 1),
              amountCents: 100000,
            ),
          ],
        ),
      ),
    )).id;
    await expectLater(
      PlanSemanticsUseCase(session: session).configure(
        ConfigurePlanSemantics(
          nodeId: incomeId,
          commitment: CommitmentKind.committed,
          usage: PlanUsage.detail,
          baselineCents: 200000,
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      PlanSemanticsUseCase(session: session).configure(
        ConfigurePlanSemantics(
          nodeId: incomeId,
          commitment: CommitmentKind.committed,
          usage: PlanUsage.budget,
          baselineCents: 50000,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('BL-05 周期收入的基准金额随规则版本物化到期次语义并可 JSON 往返', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    final ruleId = await createRecurringActivity(
      session: session,
      title: '自由职业收入',
      direction: PlanBudgetDirection.inflow,
      amountCents: 2000000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2027, 1, 5),
      baselineCents: 800000,
    );
    final rule = session.planRecurrences.byId(ruleId)!;
    expect(rule.defaults.baselineCents, 800000);

    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, isNotEmpty);
    final nodeId = occurrences.first.nodeId;
    expect(session.planSemantics.of(nodeId)?.baselineCents, 800000);
    expect(session.planBudgetView.byId(nodeId)?.amountCents, 2000000);

    final roundTrip = PlanRecurrenceDefaults.fromJson(
      const PlanRecurrenceDefaults(baselineCents: 800000).toJson(),
    );
    expect(roundTrip.baselineCents, 800000);
    final parsed = PlanSemantics(
      nodeId: 'n1',
      commitment: CommitmentKind.committed,
      baselineCents: 800000,
    );
    expect(PlanSemantics.fromJson(parsed.toJson()).baselineCents, 800000);
  });
}
