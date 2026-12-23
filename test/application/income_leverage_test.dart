import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/income_leverage.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/income_leverage.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('IL-01 收入负债比上限默认 20%，写入后派生读取新值并可 JSON 往返', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
    );
    expect(defaultIncomeLeverageLimitPercent, 20);
    expect(session.view.incomeLeverageLimitPercent, 20);

    await SetIncomeLeverageLimitUseCase(session: session)(percent: 35);
    expect(session.view.incomeLeverageLimitPercent, 35);

    final op = IncomeLeverageLimitSet(
      id: 'lev-1',
      deviceId: 'dev',
      recordedAt: DateTime(2026, 12, 15),
      percent: 40,
    );
    final parsed = Op.fromJson(op.toJson());
    expect(parsed, isA<IncomeLeverageLimitSet>());
    expect((parsed as IncomeLeverageLimitSet).percent, 40);

    await expectLater(
      SetIncomeLeverageLimitUseCase(session: session)(percent: 101),
      throwsArgumentError,
    );
    await expectLater(
      SetIncomeLeverageLimitUseCase(session: session)(percent: -1),
      throwsArgumentError,
    );
  });

  test('IL-02 没有收入计划时预期收入回退为最近 12 个月实际收入，按曲线缺口判定', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: null,
      amountCents: 1000000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 1, 12),
    );
    expect(session.view.totalFundsCents, 1000000);

    final ok = checkBudgetIncomeLeverage(
      session: session,
      addedFloorCents: 1100000,
    );
    expect(ok.expectedIncomeCents, 1000000);
    expect(ok.gapCents, 100000);
    expect(ok.exceeded, isFalse);

    final over = checkBudgetIncomeLeverage(
      session: session,
      addedFloorCents: 1300000,
    );
    expect(over.expectedIncomeCents, 1000000);
    expect(over.gapCents, 300000);
    expect(over.exceeded, isTrue);
    expect(over.ratio, closeTo(0.3, 1e-9));
    expect(over.limitPercent, 20);
    expect(over.overLimitCents, 100000);
  });

  test('IL-03 预期收入来自收入计划，且上限可配置后判定随之放宽', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    await createUnifiedIncomePlan(
      session: session,
      title: '年终奖',
      amountCents: 2000000,
      day: DateTime(2027, 1, 10),
    );

    final check = checkBudgetIncomeLeverage(
      session: session,
      addedFloorCents: 500000,
    );
    expect(check.expectedIncomeCents, 2000000);
    expect(check.gapCents, 500000);
    expect(check.exceeded, isTrue);

    await SetIncomeLeverageLimitUseCase(session: session)(percent: 30);
    final relaxed = checkBudgetIncomeLeverage(
      session: session,
      addedFloorCents: 500000,
    );
    expect(relaxed.limitPercent, 30);
    expect(relaxed.exceeded, isFalse);
  });

  test('IL-04 收入记账候选把收入目标单列并排在前面，标签显示为收入目标', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 15, 12),
    );
    final goal = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '2027 收入目标',
        direction: PlanBudgetDirection.inflow,
        amountCents: 5000000,
        period: PlanBudgetPeriod(
          start: DateTime(2027, 1, 1),
          end: DateTime(2027, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: goal.id,
        commitment: CommitmentKind.discretionary,
        usage: PlanUsage.budget,
      ),
    );
    await createUnifiedIncomePlan(
      session: session,
      title: '一次性奖金',
      amountCents: 100000,
      day: DateTime(2026, 12, 20),
    );

    final candidates = planCandidatesForEntry(
      session,
      flow: FlowKind.income,
      occurredAt: DateTime(2026, 12, 20),
    );
    expect(candidates.first.nodeId, goal.id);
    expect(candidates.first.isIncomeGoal, isTrue);
    expect(candidates.first.kindLabel, '收入目标');
    expect(
      candidates.any(
        (candidate) => !candidate.isIncomeGoal && candidate.kindLabel == '收入计划',
      ),
      isTrue,
    );
  });
}
