import '../../domain/model/op.dart';
import '../../domain/model/budget.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_migration.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_funding.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../../domain/plan_recurrence_schedule.dart';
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
    this.migratedBudgetNodes = 0,
    this.pendingBudgetNodes = 0,
    this.migratedRules = 0,
    this.pendingRules = 0,
    this.retiredDueCompanions = 0,
  });

  final int migratedPlans;
  final int migratedFlows;
  final int pendingPlans;
  final int pendingFlows;
  final int migratedBudgets;
  final int pendingBudgets;

  /// 旧「支出预算」统一节点（不是周期规则）迁成预算规则的条数。
  final int migratedBudgetNodes;
  final int pendingBudgetNodes;
  final int migratedRules;
  final int pendingRules;

  /// 这次封存掉的历史待收待还伴生节点数。
  final int retiredDueCompanions;
}

/// 单条旧规则最多转换的期次数；超过只进待处理，不猜。
const int _ruleOccurrenceCap = 240;

/// 旧规则期次上留下的操作痕迹：关联的流水、跳过、取消、删除。
final class _RuleOccurrenceRefs {
  final Map<String, Map<String, int>> settlements = {};
  final Set<String> skipped = {};
  final Set<String> cancelled = {};
  final Set<String> deleted = {};

  Iterable<String> get allFlowIds => {
    ...settlements.keys,
    ...skipped,
    ...cancelled,
    ...deleted,
  };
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
    for (final plan in session.legacyPlanning.plans) {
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
    for (final flow in session.legacyPlanning.flows) {
      // 周期规则的期次随整条规则转换，不单独成条。
      if (flow.spec.sourceRuleId != null) continue;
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
    // 上一版「支出预算」是一次性 PlanBudgetNode；现在预算是一种周期规则。
    // 把还活跃、没有规则来源的旧预算节点包成预算规则，原节点当首期。
    var migratedBudgetNodes = 0;
    var pendingBudgetNodes = 0;
    final occurrenceNodeIds = {
      for (final occurrences in session.planRecurrences.occurrences.values)
        for (final occurrence in occurrences) occurrence.nodeId,
    };
    final closedBudgetNodeIds = session
        .planBudgetLifecycleOn(session.now)
        .closedNodeIds;
    for (final node in session.planBudgetView.nodes) {
      if (node.parentId != null) continue;
      if (occurrenceNodeIds.contains(node.id)) continue;
      if (closedBudgetNodeIds.contains(node.id)) continue;
      final usage = session.planSemantics.of(node.id)?.usage ?? PlanUsage.budget;
      if (usage != PlanUsage.budget) continue;
      if (session.planMigration.linkOf(
            LegacyPlanSourceKind.budgetNode,
            node.id,
          ) !=
          null) {
        continue;
      }
      final reason = _budgetNodePendingReason(node);
      if (reason != null) {
        await _recordPending(
          LegacyPlanSourceKind.budgetNode,
          node.id,
          reason,
        );
        pendingBudgetNodes++;
        continue;
      }
      await _migrateBudgetNode(node);
      migratedBudgetNodes++;
    }
    var migratedRules = 0;
    var pendingRules = 0;
    for (final rule in session.legacyPlanning.rules) {
      if (session.planMigration.linkOf(
            LegacyPlanSourceKind.recurringRule,
            rule.id,
          ) !=
          null) {
        continue;
      }
      final reason = _rulePendingReason(rule);
      if (reason != null) {
        await _recordPending(
          LegacyPlanSourceKind.recurringRule,
          rule.id,
          reason,
        );
        pendingRules++;
        continue;
      }
      await _migrateRule(rule);
      migratedRules++;
    }
    final retiredDueCompanions = await _retireDueCompanions();
    return PlanMigrationSummary(
      migratedPlans: migratedPlans,
      migratedFlows: migratedFlows,
      pendingPlans: pendingPlans,
      pendingFlows: pendingFlows,
      migratedBudgets: migratedBudgets,
      pendingBudgets: pendingBudgets,
      migratedBudgetNodes: migratedBudgetNodes,
      pendingBudgetNodes: pendingBudgetNodes,
      migratedRules: migratedRules,
      pendingRules: pendingRules,
      retiredDueCompanions: retiredDueCompanions,
    );
  }

  /// 封存历史上由单笔流水自动生成的待收待还伴生节点。
  ///
  /// 待收待还现在只在对象名下记欠条，计划由对象排期规则生成；这些按流水
  /// 原有日期原地生成的一次性节点不再有来源，封存后不再出现在计划视图里。
  /// 只封存，不删事件，账户余额与欠条都不受影响；已经封存的直接跳过，
  /// 因此可以重复执行。
  Future<int> _retireDueCompanions() async {
    final lifecycle = session.planBudgetLifecycleOn(session.now);
    final view = session.planBudgetView;
    final legacy = <String>[
      for (final policy in session.planSemantics.all)
        if (policy.usage == PlanUsage.due &&
            (policy.sourceTxnId ?? '').isNotEmpty &&
            view.byId(policy.nodeId) != null &&
            !lifecycle.closedNodeIds.contains(policy.nodeId))
          policy.nodeId,
    ];
    if (legacy.isEmpty) return 0;
    final day = planBudgetDay(session.now);
    await session.run((tx) async {
      for (final nodeId in legacy) {
        tx.append(
          (id, now) => PlanBudgetNodeClosed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: nodeId,
            effectiveOn: day,
          ),
        );
      }
    });
    return legacy.length;
  }

  /// 丢弃所有无法转换的旧记录。
  ///
  /// 不删除事件，只写一条丢弃决定：这些旧来源不再被任何视图读取。迁移本
  /// 身不猜测，不符合条件的记录只在这里由用户手动丢弃。
  Future<int> discardPending() async {
    final pending = session.planMigration.pending.toList();
    if (pending.isEmpty) return 0;
    await session.run((tx) async {
      for (final link in pending) {
        tx.append(
          (id, now) => PlanMigrationLinkRecorded(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            link: PlanMigrationLink(
              sourceKind: link.sourceKind,
              sourceId: link.sourceId,
              discarded: true,
            ),
          ),
        );
      }
    });
    return pending.length;
  }

  // ---- 旧周期规则 ----

  String? _rulePendingReason(RecurringRule rule) {
    if (rule.versions.isEmpty) return '周期规则没有版本';
    if (rule.planId != null) {
      return '属于旧专项目标的周期规则需要先迁移目标与父子分配';
    }
    final first = rule.versions.first;
    for (final version in rule.versions) {
      if (version.kind == PlanKind.transfer) {
        return '资金转移的周期规则属于账户层事实，不转换成计划';
      }
      if (version.kind.isAdvance) {
        return '应收应付的归还期次属于往来事实，按分层不自动转换';
      }
      if (version.kind != first.kind) {
        return '各版本的方向不一致，统一规则的方向固定';
      }
      if (version.recurrence.unit != first.recurrence.unit ||
          version.recurrence.interval != first.recurrence.interval) {
        return '各版本的周期单位或间隔不一致，统一规则只支持固定锚点';
      }
      if (version.endDate != first.endDate) {
        return '各版本的结束日期不一致，统一规则只认最近一版';
      }
      if (version.amount.minCents != version.amount.expectedCents ||
          version.amount.maxCents != version.amount.expectedCents) {
        return '金额区间的上下界尚未在统一节点中表达';
      }
    }
    final refs = _ruleRefs(rule.id);
    final through = _ruleThroughDay(rule, refs);
    final slotDays = {
      for (final slot in planRecurrenceSlots(_ruleOf(rule, first, 'draft'), through))
        slot.period.start,
    };
    if (slotDays.length > _ruleOccurrenceCap) {
      return '期次超过 $_ruleOccurrenceCap 期，需要人工确认后再转换';
    }
    for (final flowId in refs.allFlowIds) {
      final day = _occurrenceDay(flowId, rule.id);
      if (day == null || !slotDays.contains(day)) {
        return '有操作的旧期次不在规则生成范围内，不能猜测补期次';
      }
    }
    for (final links in refs.settlements.values) {
      for (final txnId in links.keys) {
        final txn = _txn(txnId);
        if (txn == null) {
          return '已关联的流水不存在，结算记录无法无损迁移';
        }
        if (txn.accountId == null) {
          return '已关联的流水没有归属账户，结算记录无法无损迁移';
        }
      }
    }
    return null;
  }

  Future<void> _migrateRule(RecurringRule rule) async {
    final refs = _ruleRefs(rule.id);
    final through = _ruleThroughDay(rule, refs);
    var ruleId = '';
    await session.run((tx) async {
      tx.append((id, now) {
        ruleId = id;
        return PlanRecurrenceRuleCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          rule: _ruleOf(rule, rule.versions.first, id),
        );
      });
      for (final version in rule.versions.skip(1)) {
        tx.append(
          (id, now) => PlanRecurrenceRuleRevised(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            rule: _ruleOf(rule, version, ruleId),
          ),
        );
      }
      if (rule.stoppedFrom != null) {
        tx.append(
          (id, now) => PlanRecurrenceRuleStopped(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            ruleId: ruleId,
            effectiveOn: planBudgetDay(rule.stoppedFrom!),
          ),
        );
      }
    });
    await PlanRecurrenceUseCase(
      session: session,
    ).materialize(MaterializePlanRecurrence(ruleId: ruleId, throughDay: through));

    final nodeByDay = {
      for (final occurrence in session.planRecurrences.occurrencesOf(ruleId))
        occurrence.period.start: occurrence.nodeId,
    };
    final kind = rule.versions.first.kind == PlanKind.income
        ? PlanSettlementKind.incomeReceived
        : PlanSettlementKind.expensePaid;
    await session.run((tx) async {
      for (final entry in refs.settlements.entries) {
        final nodeId = nodeByDay[_occurrenceDay(entry.key, rule.id)!]!;
        for (final link in entry.value.entries) {
          final txn = _txn(link.key)!;
          tx.append(
            (id, now) => PlanFundingSettlementConfirmed(
              id: id,
              deviceId: tx.deviceId,
              recordedAt: now,
              settlement: PlanSettlementConfirmed(
                id: id,
                kind: kind,
                nodeId: nodeId,
                accountId: txn.accountId!,
                amountCents: link.value,
                occurredOn: planBudgetDay(txn.occurredAt),
                ledgerTxnId: txn.id,
              ),
            ),
          );
        }
      }
      for (final flowId in {
        ...refs.skipped,
        ...refs.cancelled,
        ...refs.deleted,
      }) {
        final day = _occurrenceDay(flowId, rule.id)!;
        tx.append(
          (id, now) => PlanBudgetNodeClosed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: nodeByDay[day]!,
            effectiveOn: day,
          ),
        );
      }
    });
    await _recordResolved(LegacyPlanSourceKind.recurringRule, rule.id, ruleId);
  }

  PlanRecurrenceRule _ruleOf(
    RecurringRule rule,
    RecurringRuleVersion version,
    String id,
  ) => PlanRecurrenceRule(
    id: id,
    title: version.title,
    direction: version.kind == PlanKind.income
        ? PlanBudgetDirection.inflow
        : PlanBudgetDirection.outflow,
    amountCents: version.amount.expectedCents,
    ownAmountCents: version.amount.expectedCents,
    unit: _legacyUnit(version.recurrence.unit),
    interval: version.recurrence.interval,
    anchorDate: planBudgetDay(rule.anchorDate),
    endingOn: version.endDate == null ? null : planBudgetDay(version.endDate!),
    placement: PlanRecurrencePlacement.onStartDay,
    effectiveFrom: planBudgetDay(version.effectiveFrom),
    defaults: PlanRecurrenceDefaults(
      categoryId: version.categoryId,
      counterpartyId: session.view.parties.byName(version.counterparty)?.id,
      preferredAccountId: version.accountId,
      usage: PlanUsage.detail,
      timingCertainty: version.timingCertainty,
      windowDays: version.windowDays,
      sourceTxnId: version.sourceTxnId,
    ),
  );

  _RuleOccurrenceRefs _ruleRefs(String ruleId) {
    final prefix = 'future:$ruleId@';
    final refs = _RuleOccurrenceRefs();
    for (final op in session.evidence.decisions) {
      switch (op) {
        case FutureFlowSettlementLinked(
          :final futureFlowId,
          :final txnId,
          :final amountCents,
        ):
          if (futureFlowId.startsWith(prefix)) {
            (refs.settlements[futureFlowId] ??= {})[txnId] = amountCents;
          }
        case FutureFlowSettlementUnlinked(:final futureFlowId, :final txnId):
          refs.settlements[futureFlowId]?.remove(txnId);
        case FutureFlowSkipped(:final futureFlowId):
          if (futureFlowId.startsWith(prefix)) refs.skipped.add(futureFlowId);
        case FutureFlowSkipUndone(:final futureFlowId):
          refs.skipped.remove(futureFlowId);
        case FutureFlowCancelled(:final futureFlowId):
          if (futureFlowId.startsWith(prefix)) refs.cancelled.add(futureFlowId);
        case FutureFlowDeleted(:final futureFlowId):
          if (futureFlowId.startsWith(prefix)) refs.deleted.add(futureFlowId);
        default:
          break;
      }
    }
    refs.settlements.removeWhere((_, links) => links.isEmpty);
    return refs;
  }

  DateTime? _occurrenceDay(String flowId, String ruleId) {
    final prefix = 'future:$ruleId@';
    if (!flowId.startsWith(prefix)) return null;
    final parsed = DateTime.tryParse(flowId.substring(prefix.length));
    return parsed == null ? null : planBudgetDay(parsed);
  }

  DateTime _ruleThroughDay(RecurringRule rule, _RuleOccurrenceRefs refs) {
    var through = _today();
    for (final flowId in refs.allFlowIds) {
      final day = _occurrenceDay(flowId, rule.id);
      if (day != null && day.isAfter(through)) through = day;
    }
    return through;
  }

  DateTime _today() {
    final now = session.now;
    return DateTime(now.year, now.month, now.day);
  }

  Txn? _txn(String id) {
    for (final txn in session.view.txnsOf()) {
      if (txn.id == id) return txn;
    }
    return null;
  }

  PlanRecurrenceUnit _legacyUnit(RecurrenceUnit unit) => switch (unit) {
    RecurrenceUnit.week => PlanRecurrenceUnit.week,
    RecurrenceUnit.month => PlanRecurrenceUnit.month,
    RecurrenceUnit.year => PlanRecurrenceUnit.year,
  };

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

  String? _budgetNodePendingReason(PlanBudgetNode node) {
    if (node.period.end == null) return '旧预算没有结束日，无法判断预算周期';
    if (_budgetNodeUnit(node.period) == null) {
      return '旧预算的期间不是标准周期，无法推断预算周期';
    }
    if (node.amountCents <= 0) return '旧预算金额无效';
    return null;
  }

  /// 把旧的一次性支出预算节点包成一条预算周期规则，原节点当首期。
  Future<void> _migrateBudgetNode(PlanBudgetNode node) async {
    final policy = session.planSemantics.of(node.id);
    final unit = _budgetNodeUnit(node.period)!;
    final start = planBudgetDay(node.period.start);
    final ownAmountCents = session.planBudgetView.ownAmountAt(node.id);
    var ruleId = '';
    await session.run((tx) async {
      tx.append((id, now) {
        ruleId = id;
        return PlanRecurrenceRuleCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          rule: PlanRecurrenceRule(
            id: id,
            title: node.title,
            direction: node.direction,
            amountCents: node.amountCents,
            ownAmountCents: ownAmountCents,
            unit: unit,
            interval: 1,
            anchorDate: start,
            placement: PlanRecurrencePlacement.spread,
            effectiveFrom: start,
            defaults: PlanRecurrenceDefaults(
              categoryId: policy?.categoryId,
              counterpartyId: policy?.counterpartyId,
              preferredAccountId: policy?.preferredAccountId,
              rolloverPolicy:
                  policy?.rolloverPolicy ?? BudgetRolloverPolicy.none,
              dailyPacingEnabled: policy?.dailyPacingEnabled ?? true,
              dailyPaceCents: policy?.dailyPaceCents,
              usage: PlanUsage.budget,
              timingCertainty:
                  policy?.timingCertainty ?? TimingCertainty.fixed,
              windowDays: policy?.windowDays ?? 0,
            ),
          ),
        );
      });
      tx.append(
        (id, now) => PlanRecurrenceMaterialized(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          occurrences: [
            PlanRecurrenceOccurrence(
              index: 0,
              key: '$ruleId:${start.toIso8601String().substring(0, 10)}',
              nodeId: node.id,
              period: node.period,
            ),
          ],
        ),
      );
    });
    await PlanRecurrenceUseCase(session: session).materialize(
      MaterializePlanRecurrence(ruleId: ruleId, throughDay: _today()),
    );
    await _recordResolved(LegacyPlanSourceKind.budgetNode, node.id, ruleId);
  }

  /// 旧预算的期间（含首尾）能对上哪种标准周期。
  PlanRecurrenceUnit? _budgetNodeUnit(PlanBudgetPeriod period) {
    final end = period.end;
    if (end == null) return null;
    final start = planBudgetDay(period.start);
    final last = planBudgetDay(end);
    if (last == start) return PlanRecurrenceUnit.day;
    if (last == DateTime(start.year, start.month, start.day + 6)) {
      return PlanRecurrenceUnit.week;
    }
    DateTime dayBefore(DateTime value) =>
        DateTime(value.year, value.month, value.day - 1);
    if (last == dayBefore(_addMonthsClamped(start, 1))) {
      return PlanRecurrenceUnit.month;
    }
    if (last == dayBefore(_addMonthsClamped(start, 3))) {
      return PlanRecurrenceUnit.quarter;
    }
    if (last == dayBefore(_addMonthsClamped(start, 12))) {
      return PlanRecurrenceUnit.year;
    }
    return null;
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

DateTime _addMonthsClamped(DateTime from, int months) {
  final total = from.month - 1 + months;
  final year = from.year + total ~/ 12;
  final month = total % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, from.day > lastDay ? lastDay : from.day);
}
