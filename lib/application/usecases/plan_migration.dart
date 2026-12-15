import '../../domain/model/op.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_migration.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../session/ledger_session.dart';
import 'plan_budget.dart';
import 'plan_recurrence.dart';
import 'plan_semantics.dart';

final class PlanMigrationSummary {
  const PlanMigrationSummary({
    required this.migratedPlans,
    required this.migratedFlows,
    required this.pendingPlans,
    required this.pendingFlows,
    required this.migratedBudgets,
    required this.pendingBudgets,
  });

  final int migratedPlans;
  final int migratedFlows;
  final int pendingPlans;
  final int pendingFlows;
  final int migratedBudgets;
  final int pendingBudgets;
}

/// 把可以无损表达的旧计划与未来收支转换成统一节点。
///
/// 每次只迁移一个来源并留下映射。已经处理过的来源直接跳过，因此中断后可以
/// 重跑；不能确定金额、期间或归属的旧记录只进入待处理清单，不猜测转换。
final class PlanMigrationUseCase {
  const PlanMigrationUseCase({required this.session});

  final LedgerSession session;

  Future<PlanMigrationSummary> migrate() async {
    var migratedPlans = 0;
    var pendingPlans = 0;
    for (final plan in session.planning.plans) {
      if (session.planMigration.linkOf(LegacyPlanSourceKind.plan, plan.id) !=
          null) {
        continue;
      }
      final reason = _planPendingReason(plan);
      if (reason != null) {
        await _recordPending(LegacyPlanSourceKind.plan, plan.id, reason);
        pendingPlans++;
        continue;
      }
      await _migratePlan(plan);
      migratedPlans++;
    }

    var migratedFlows = 0;
    var pendingFlows = 0;
    for (final flow in session.planning.flows) {
      if (session.planMigration.linkOf(
            LegacyPlanSourceKind.futureFlow,
            flow.spec.id,
          ) !=
          null) {
        continue;
      }
      final reason = _flowPendingReason(flow);
      if (reason != null) {
        await _recordPending(
          LegacyPlanSourceKind.futureFlow,
          flow.spec.id,
          reason,
        );
        pendingFlows++;
        continue;
      }
      await _migrateFlow(flow);
      migratedFlows++;
    }

    var migratedBudgets = 0;
    var pendingBudgets = 0;
    for (final envelope in session.legacyBudgetNow.envelopes) {
      if (session.planMigration.linkOf(
            LegacyPlanSourceKind.budget,
            envelope.planId,
          ) !=
          null) {
        continue;
      }
      final reason = _budgetPendingReason(envelope);
      if (reason != null) {
        await _recordPending(
          LegacyPlanSourceKind.budget,
          envelope.planId,
          reason,
        );
        pendingBudgets++;
        continue;
      }
      await _migrateBudget(envelope);
      migratedBudgets++;
    }
    return PlanMigrationSummary(
      migratedPlans: migratedPlans,
      migratedFlows: migratedFlows,
      pendingPlans: pendingPlans,
      pendingFlows: pendingFlows,
      migratedBudgets: migratedBudgets,
      pendingBudgets: pendingBudgets,
    );
  }

  String? _budgetPendingReason(BudgetEnvelope envelope) {
    if (envelope.carriedCents != 0) {
      return '已经结转的旧余额需要先确定归属日期，不能只迁规则而丢掉余额';
    }
    if (envelope.reservedForPlansCents != 0) {
      return '已经向专项目标让出的旧预算份额需要先迁移目标关系';
    }
    if (envelope.scope == BudgetScope.category &&
        (envelope.categoryId == null || envelope.categoryId!.isEmpty)) {
      return '类目预算缺少类目，不能猜测迁移';
    }
    if (envelope.incomeLinked) {
      return '收入联动开关尚未转换为统一策略';
    }
    if (envelope.direction == PlanDirection.inflow &&
        envelope.dailyPaceCents != null) {
      return '收入预算不保留支出专用的固定日均节奏';
    }
    return null;
  }

  Future<void> _migrateBudget(BudgetEnvelope envelope) async {
    final category = envelope.scope == BudgetScope.category
        ? session.view.categories.byId(envelope.categoryId)
        : null;
    final title =
        category?.name ??
        (envelope.direction == PlanDirection.inflow ? '旧收入预算' : '旧支出预算');
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: title,
        direction: envelope.direction == PlanDirection.inflow
            ? PlanBudgetDirection.inflow
            : PlanBudgetDirection.outflow,
        amountCents: envelope.allocatedCents,
        unit: _recurrenceUnit(envelope.period),
        interval: envelope.periodInterval,
        anchorDate: envelope.periodStart,
        defaults: PlanRecurrenceDefaults(
          categoryId: envelope.categoryId,
          commitment: CommitmentKind.discretionary,
          rolloverPolicy: envelope.rolloverPolicy,
          dailyPacingEnabled: envelope.dailyPacingEnabled,
          dailyPaceCents: envelope.dailyPaceCents,
        ),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: envelope.periodStart,
      ),
    );
    await _recordResolved(LegacyPlanSourceKind.budget, envelope.planId, ruleId);
  }

  String? _planPendingReason(Plan plan) {
    final spec = plan.spec;
    if (plan.closed) return '已关闭计划保留为历史，不自动重开';
    if (spec.targetCents == null ||
        spec.targetDirection == null ||
        spec.startAt == null ||
        spec.endAt == null) {
      return '只有金额、方向和完整期间的专项目标可以自动转换';
    }
    if (spec.sinkingMode ||
        spec.periodicSaveCents != null ||
        spec.fundedByBudgetId != null ||
        spec.collect != PlanCollect.none) {
      return '预留、月度留存或派生归集语义尚未完成无损转换';
    }
    if (session.planning.flows.any((flow) => flow.planId == plan.id)) {
      return '带有成员的旧计划需要同时转换成员和父子分配';
    }
    return null;
  }

  Future<void> _migratePlan(Plan plan) async {
    final spec = plan.spec;
    final direction = spec.targetDirection == PlanTargetDirection.inflow
        ? PlanBudgetDirection.inflow
        : PlanBudgetDirection.outflow;
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: spec.title,
        direction: direction,
        amountCents: spec.targetCents!,
        period: PlanBudgetPeriod(start: spec.startAt!, end: spec.endAt!),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        commitment: CommitmentKind.committed,
      ),
    );
    await _recordResolved(LegacyPlanSourceKind.plan, plan.id, ref.id);
  }

  String? _flowPendingReason(FutureFlow flow) {
    final spec = flow.spec;
    if (spec.kind != PlanKind.expense && spec.kind != PlanKind.income) {
      return '资金转移、应收和应付属于账户或往来事实，不转换成计划预算';
    }
    if (spec.sourceRuleId != null) {
      return '周期流水需要先转换整条规则，不能只复制一个期次';
    }
    if (spec.expectedAt == null || spec.expectedWindow != null) {
      return '没有唯一到期日的旧流水不能无损转换成单日或固定投影';
    }
    if (spec.amount.minCents != spec.amount.expectedCents ||
        spec.amount.maxCents != spec.amount.expectedCents) {
      return '金额区间的上下界尚未在统一节点中表达';
    }
    final planId = flow.planId;
    if (planId != null &&
        session.planMigration
                .linkOf(LegacyPlanSourceKind.plan, planId)
                ?.targetId ==
            null) {
      return '所属旧计划尚未转换成功';
    }
    return null;
  }

  Future<void> _migrateFlow(FutureFlow flow) async {
    final spec = flow.spec;
    final day = DateTime(
      spec.expectedAt!.year,
      spec.expectedAt!.month,
      spec.expectedAt!.day,
    );
    final planId = flow.planId;
    final parentId = planId == null
        ? null
        : session.planMigration
              .linkOf(LegacyPlanSourceKind.plan, planId)
              ?.targetId;
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        parentId: parentId,
        title: spec.title,
        direction: spec.kind == PlanKind.income
            ? PlanBudgetDirection.inflow
            : PlanBudgetDirection.outflow,
        amountCents: spec.amount.expectedCents,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: day,
              amountCents: spec.amount.expectedCents,
            ),
          ],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        categoryId: spec.categoryId,
        preferredAccountId: spec.accountId,
        commitment: spec.commitment,
      ),
    );
    await _recordResolved(LegacyPlanSourceKind.futureFlow, spec.id, ref.id);
  }

  Future<void> _recordPending(
    LegacyPlanSourceKind kind,
    String sourceId,
    String reason,
  ) async {
    final link = PlanMigrationLink(
      sourceKind: kind,
      sourceId: sourceId,
      pendingReason: reason,
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanMigrationLinkRecorded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          link: link,
        ),
      );
    });
  }

  Future<void> _recordResolved(
    LegacyPlanSourceKind kind,
    String sourceId,
    String targetId,
  ) async {
    final link = PlanMigrationLink(
      sourceKind: kind,
      sourceId: sourceId,
      targetId: targetId,
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanMigrationLinkRecorded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          link: link,
        ),
      );
    });
  }

  PlanRecurrenceUnit _recurrenceUnit(BudgetPeriodUnit unit) => switch (unit) {
    BudgetPeriodUnit.day => PlanRecurrenceUnit.day,
    BudgetPeriodUnit.week => PlanRecurrenceUnit.week,
    BudgetPeriodUnit.month => PlanRecurrenceUnit.month,
    BudgetPeriodUnit.quarter => PlanRecurrenceUnit.quarter,
    BudgetPeriodUnit.year => PlanRecurrenceUnit.year,
  };
}
