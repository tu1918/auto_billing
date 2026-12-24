import 'derive_budget.dart';
import 'funding_reservation_usage.dart';
import 'model/budget.dart';
import 'model/category.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/plan.dart';
import 'model/plan_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/spending_plan_view.dart';
import 'plan_effects.dart';
import 'derive_plan_budget.dart';
import 'derive_plan_recurrence.dart';
import 'derive_plan_semantics.dart';
import 'model/budget_view.dart';
import 'model/plan_budget.dart';
import 'model/plan_budget_lifecycle.dart';
import 'model/plan_recurrence.dart';
import 'model/plan_semantics.dart';
import 'plan_budget_compatibility.dart';
import 'plan_recurrence_schedule.dart';

const _openStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

/// 规划页面用的预算周期上限：24 个月覆盖计划派生的流水窗口。
const _budgetHorizonDays = 730;

enum _Kind { income, expense, slotOut, saving, budgetFloor, transferIn, transferOut }

final class _Ev {
  _Ev(
    this.day,
    this.id,
    this.cents,
    this.kind, {
    this.planId,
    this.title = '',
    this.isBudget = false,
    this.isDebt = false,
    this.isDraft = false,
    this.isReceivable = false,
  });

  final DateTime day;
  final String id;
  int cents;
  final _Kind kind;
  final String? planId;
  final String title;

  /// 由预算占位生成：不进关键节点列表。
  final bool isBudget;

  /// 待还（还债）流出。
  final bool isDebt;

  /// 用户在规划页写进去的「想做的支出」草稿。
  final bool isDraft;

  /// 待回笼（应收 / 债权）：到账日进现金流入，但不属于本期确定性收入。
  final bool isReceivable;

  bool get isIn => kind == _Kind.income || kind == _Kind.transferIn;
}

DateTime _dayOf(DateTime v) => DateTime(v.year, v.month, v.day);

/// 支出规划：可支配起点、硬性承诺、余额曲线最低点（最多可支出）与关键节点。
///
/// 口径（与产品约定一致）：
/// - 起点只有两种：账户自由现金池（全部资金），或某个支出型计划的剩余额度；
///   两者都没有时不给可支配金额，只提示原因。
/// - 进曲线的事件：已承诺与预计的收支流水、预算硬占位下限、用户明确设了
///   每月留存的攒钱目标月留。按截止日反推的攒钱月留只提示，不进曲线。
/// - 约束窗口：今天 → 最后一笔已知承诺，至少 12 个月。
/// - 最多可支出 = 窗口内每条事件走完后的余额最低点；低于 0 时是缺口。
/// - 预算上限只做软校验：按各预算上限花，最低点若跌破 0 就报
///   「占用其他预算 ¥X」，不改变可支配金额本身。
SpendingPlanView deriveSpendingPlan({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime now,
  required bool accountTrackingEnabled,
  PlanView? planView,
  BudgetView? budget,
  PlanBudgetView? planBudgetTree,
  PlanSemanticsView? planSemantics,
  PlanRecurrenceView? recurrence,
  String? scopePlanId,
  required DateTime rangeStart,
  List<SpendingPlanDraft> drafts = const [],
  Map<String, int> amountOverrides = const {},
  required DateTime rangeEnd,
}) {
  final today = _dayOf(now);
  final requestedStart = _dayOf(rangeStart);
  final displayStart = requestedStart.isBefore(today) ? today : requestedStart;
  final displayEnd = _dayOf(rangeEnd);
  final generationEnd = DateTime(
    today.year,
    today.month,
    today.day + _budgetHorizonDays,
  );
  final tree = planBudgetTree ?? derivePlanBudgetView(evidence);
  final semanticsView = planSemantics ?? derivePlanSemantics(evidence);
  final recurrenceView = recurrence ?? derivePlanRecurrenceView(evidence);
  final lifecycle = derivePlanBudgetLifecycleView(
    evidence: evidence,
    day: today,
  );
  Plan? planOf(String id) =>
      planView?.summaryById(id)?.plan ?? planning.planById(id);

  // ---- 起点 ----------------------------------------------------------
  final poolAccountIds = <String>{
    for (final account in ledger.accounts)
      if (!account.deleted &&
          account.countsAsAsset &&
          !account.isLiability &&
          !account.isInvestment)
        account.id,
  };
  var anchorKind = SpendingAnchorKind.unavailable;
  var anchorTitle = '全部资金';
  String? unavailableReason;
  int? poolCents;
  String? planScopeId;

  if (scopePlanId != null) {
    final plan = planOf(scopePlanId);
    final spec = plan?.spec;
    if (plan != null &&
        spec != null &&
        spec.targetCents != null &&
        spec.targetDirection == PlanTargetDirection.outflow &&
        !plan.closed) {
      anchorKind = SpendingAnchorKind.plan;
      anchorTitle = spec.title;
      planScopeId = plan.id;
      final legacySettled = planning.settledByPlan[plan.id];
      final spent = legacySettled != null
          ? legacySettled.outCents
          : planView?.summaryById(plan.id)?.actualSpentCents ?? 0;
      final left = spec.targetCents! - spent;
      poolCents = left > 0 ? left : 0;
    } else {
      unavailableReason = '这个计划没有可用的支出额度';
    }
  } else if (ledger.accounts.isNotEmpty && poolAccountIds.isEmpty) {
    unavailableReason = '还没有计入现金池的账户，选择账本计划后可按计划额度规划';
  } else {
    anchorKind = SpendingAnchorKind.account;
    final totalPool = ledger.totalFundsCents;
    var reservedSaved = 0;
    for (final funding in planning.fundings) {
      reservedSaved += funding.savedCents;
    }
    reservedSaved += remainingFreeFundsReservations(
      evidence: evidence,
      ledger: ledger,
      planning: planning,
      at: now,
    ).values.fold<int>(0, (sum, cents) => sum + cents);
    poolCents = totalPool - reservedSaved;
  }

  final fundingById = <String, PlanFunding>{
    for (final funding in planning.fundings) funding.planId: funding,
  };

  // ---- 事件 ----------------------------------------------------------
  final events = <_Ev>[];
  final softBudgetEvents = <_Ev>[];
  final savingHints = <SpendingSavingHint>[];

  if (planScopeId != null) {
    _addScopeFlows(
      events,
      planning: planning,
      semantics: semanticsView,
      scopePlanId: planScopeId,
      today: today,
      generationEnd: generationEnd,
    );
  } else if (anchorKind == SpendingAnchorKind.account) {
    _addAccountFlows(
      events,
      planning: planning,
      semantics: semanticsView,
      fundingById: fundingById,
      poolAccountIds: poolAccountIds,
      today: today,
      generationEnd: generationEnd,
    );
    _addBudgetEvents(
      evidence: evidence,
      ledger: ledger,
      planning: planning,
      budget: budget,
      tree: tree,
      semantics: semanticsView,
      recurrenceView: recurrenceView,
      lifecycle: lifecycle,
      now: now,
      today: today,
      generationEnd: generationEnd,
      hard: events,
      soft: softBudgetEvents,
    );
    _addSavingEvents(
      events,
      planning: planning,
      planView: planView,
      fundingById: fundingById,
      today: today,
      generationEnd: generationEnd,
      hints: savingHints,
    );
  } else {
    // 没有起点时仍然给相对收支节点，只是不算可支配金额。
    _addAccountFlows(
      events,
      planning: planning,
      semantics: semanticsView,
      fundingById: fundingById,
      poolAccountIds: poolAccountIds,
      today: today,
      generationEnd: generationEnd,
    );
  }

  // ---- 想做的支出草稿：只在本次试算里生效，不写账本 --------------------
  for (final draft in drafts) {
    if (draft.cents <= 0) continue;
    final day = _clampFrom(_dayOf(draft.day), today);
    if (!day.isBefore(generationEnd)) continue;
    final title = draft.title.trim();
    events.add(
      _Ev(
        day,
        'draft:${draft.id}',
        draft.cents,
        _Kind.expense,
        title: title.isEmpty ? '支出' : title,
        isDraft: true,
      ),
    );
  }

  // ---- 临时调整金额的原始值（用于还原与实例展示） ----------------------
  final originalCentsById = <String, int>{};
  for (final event in [...events, ...softBudgetEvents]) {
    originalCentsById.putIfAbsent(event.id, () => event.cents);
  }
  for (final event in [...events, ...softBudgetEvents]) {
    final override = amountOverrides[event.id];
    if (override == null || override <= 0) continue;
    event.cents = override;
  }

  int compareEvents(_Ev a, _Ev b) {
    final byDay = a.day.compareTo(b.day);
    if (byDay != 0) return byDay;
    final aOut = a.isIn ? 1 : 0;
    final bOut = b.isIn ? 1 : 0;
    if (aOut != bOut) return aOut - bOut;
    return a.id.compareTo(b.id);
  }

  events.sort(compareEvents);
  softBudgetEvents.sort(compareEvents);

  // 约束窗口：今天 → 最后一笔已知承诺，至少 12 个月。
  var lastCommitment = DateTime(today.year, today.month, today.day + 365);
  for (final event in events) {
    if (event.isBudget) continue;
    if (event.kind == _Kind.income || event.kind == _Kind.transferIn) continue;
    final end = DateTime(event.day.year, event.day.month, event.day.day + 1);
    if (end.isAfter(lastCommitment)) lastCommitment = end;
  }
  final horizonEnd = lastCommitment;

  final startingPool = poolCents ?? 0;
  final hardWalk = _walk(
    events.where((e) => e.day.isBefore(horizonEnd)).toList(),
    startingPool,
    fundingById,
  );
  final softEvents = [
    for (final event in events)
      if (event.kind != _Kind.budgetFloor) event,
    ...softBudgetEvents,
  ]..sort(compareEvents);
  final softWalk = _walk(
    softEvents.where((e) => e.day.isBefore(horizonEnd)).toList(),
    startingPool,
    fundingById,
  );

  final anchorAvailable = anchorKind != SpendingAnchorKind.unavailable;
  final hardMin = hardWalk.minCents;
  final softMin = softWalk.minCents;

  final shortfallCents = anchorAvailable && hardMin < 0 ? -hardMin : 0;
  final int overflow;
  if (!anchorAvailable) {
    overflow = 0;
  } else if (softMin < 0) {
    overflow = hardMin >= 0 ? -softMin : hardMin - softMin;
  } else {
    overflow = 0;
  }

  // ---- 合计 ----------------------------------------------------------
  var inflowCents = 0;
  var expectedIncomeCents = 0;
  var receivableCents = 0;
  var hardOutflowCents = 0;
  var debtRepaymentCents = 0;
  var savingCents = 0;
  var budgetCents = 0;
  var hasCommittedOut = false;
  for (final event in events) {
    if (!event.day.isBefore(horizonEnd)) continue;
    if (event.isIn) {
      if (event.kind == _Kind.income) {
        inflowCents += event.cents;
        if (event.isReceivable) {
          receivableCents += event.cents;
        } else {
          expectedIncomeCents += event.cents;
        }
      }
      continue;
    }
    hardOutflowCents += event.cents;
    if (event.isDebt) debtRepaymentCents += event.cents;
    if (event.kind == _Kind.saving) savingCents += event.cents;
    if (event.kind == _Kind.budgetFloor) budgetCents += event.cents;
    if (event.kind != _Kind.transferOut) hasCommittedOut = true;
  }
  final incomeMissing = hasCommittedOut && inflowCents == 0;

  // ---- 关键节点（展示区间） -------------------------------------------
  final byDay = <DateTime, List<_Ev>>{};
  for (final event in events) {
    if (event.isBudget) continue;
    if (event.day.isBefore(displayStart)) continue;
    if (!event.day.isBefore(displayEnd)) continue;
    if (!event.day.isBefore(horizonEnd)) continue;
    byDay.putIfAbsent(event.day, () => []).add(event);
  }
  final nodeDays = byDay.keys.toList()..sort();
  final nodes = <SpendingPlanNode>[];
  for (final day in nodeDays) {
    final dayEvents = byDay[day]!..sort(compareEvents);
    var delta = 0;
    final items = <SpendingNodeItem>[];
    for (final event in dayEvents) {
      final signed = event.isIn ? event.cents : -event.cents;
      delta += signed;
      items.add(
        SpendingNodeItem(
          title: event.title,
          cents: signed,
          kind: switch (event.kind) {
            _Kind.income => SpendingNodeItemKind.income,
            _Kind.expense || _Kind.slotOut => SpendingNodeItemKind.expense,
            _Kind.saving => SpendingNodeItemKind.saving,
            _Kind.budgetFloor => SpendingNodeItemKind.expense,
            _Kind.transferIn || _Kind.transferOut =>
              SpendingNodeItemKind.transfer,
          },
        ),
      );
    }
    nodes.add(
      SpendingPlanNode(
        day: day,
        items: List.unmodifiable(items),
        deltaCents: delta,
        balanceAfterCents: anchorAvailable
            ? hardWalk.dayEndBalance[day]
            : null,
        isShortfallDay:
            anchorAvailable && hardMin < 0 && hardWalk.firstNegativeDay == day,
      ),
    );
  }

  // ---- 计划实例（展示区间，含预算占位与想做的支出） ---------------------
  final instances = <SpendingPlanInstance>[];
  void addInstance(_Ev event) {
    final signed = event.isIn ? event.cents : -event.cents;
    final baseRaw = originalCentsById[event.id] ?? event.cents;
    final baseSigned = event.isIn ? baseRaw : -baseRaw;
    instances.add(
      SpendingPlanInstance(
        id: event.id,
        day: event.day,
        title: event.title,
        cents: signed,
        baseCents: baseSigned,
        kind: switch (event.kind) {
          _Kind.income => SpendingNodeItemKind.income,
          _Kind.expense ||
          _Kind.slotOut ||
          _Kind.budgetFloor => SpendingNodeItemKind.expense,
          _Kind.saving => SpendingNodeItemKind.saving,
          _Kind.transferIn ||
          _Kind.transferOut => SpendingNodeItemKind.transfer,
        },
        isBudget: event.isBudget,
        isDebt: event.isDebt,
        isDraft: event.isDraft,
        isOverridden: amountOverrides.containsKey(event.id),
        isReceivable: event.isReceivable,
      ),
    );
  }
  final seenInstanceIds = <String>{};
  for (final event in [...events, ...softBudgetEvents]) {
    if (event.day.isBefore(displayStart)) continue;
    if (!event.day.isBefore(displayEnd)) continue;
    if (!event.day.isBefore(horizonEnd)) continue;
    if (!seenInstanceIds.add(event.id)) continue;
    addInstance(event);
  }
  instances.sort((a, b) {
    final byDay = a.day.compareTo(b.day);
    if (byDay != 0) return byDay;
    final aIn = a.isInflow ? 1 : 0;
    final bIn = b.isInflow ? 1 : 0;
    if (aIn != bIn) return aIn - bIn;
    return a.id.compareTo(b.id);
  });
  // ---- 曲线 ----------------------------------------------------------
  final curve = <SpendingCurvePoint>[
    SpendingCurvePoint(day: today, balanceCents: startingPool),
  ];
  final balanceDays = hardWalk.dayEndBalance.keys.toList()..sort();
  for (final day in balanceDays) {
    curve.add(
      SpendingCurvePoint(day: day, balanceCents: hardWalk.dayEndBalance[day]!),
    );
  }

  return SpendingPlanView(
    anchorKind: anchorKind,
    anchorTitle: anchorTitle,
    anchorPlanId: planScopeId,
    unavailableReason: unavailableReason,
    poolCents: poolCents,
    maxSpendableCents: anchorAvailable ? hardMin : null,
    shortfallAt: anchorAvailable && hardMin < 0
        ? hardWalk.firstNegativeDay
        : null,
    shortfallCents: shortfallCents,
    budgetOverflowCents: overflow,
    hardOutflowCents: hardOutflowCents,
    inflowCents: inflowCents,
    expectedIncomeCents: expectedIncomeCents,
    receivableCents: receivableCents,
    debtRepaymentCents: debtRepaymentCents,
    savingCents: savingCents,
    budgetCents: budgetCents,
    instances: List.unmodifiable(instances),
    incomeMissing: anchorAvailable && incomeMissing,
    savingHints: List.unmodifiable(savingHints),
    nodes: List.unmodifiable(nodes),
    curve: List.unmodifiable(curve),
    rangeStart: displayStart,
    rangeEnd: displayEnd,
    horizonEnd: horizonEnd,
  );
}

// ---------------------------------------------------------------- 事件来源

/// 收入期次进入规划曲线的金额：设了基准就按基准（扣掉已入账部分），
/// 没设基准沿用计划金额，和原来一样。
int _plannedIncomeCents({
  required FutureFlow flow,
  required PlanSemanticsView semantics,
}) {
  final baseline = semantics.of(flow.spec.id)?.baselineCents;
  if (baseline == null) return flow.remainingCents;
  final planned = baseline - flow.settledCents;
  if (planned <= 0) return 0;
  return planned > flow.remainingCents ? flow.remainingCents : planned;
}

void _addScopeFlows(
  List<_Ev> events, {
  required PlanningView planning,
  required PlanSemanticsView semantics,
  required String scopePlanId,
  required DateTime today,
  required DateTime generationEnd,
}) {
  for (final flow in planning.flows) {
    if (flow.planId != scopePlanId) continue;
    if (!_openStates.contains(flow.state)) continue;
    final remaining = flow.remainingCents;
    if (remaining <= 0) continue;
    final spec = flow.spec;
    final firstDay = spec.expectedAt ?? spec.expectedWindow?.from;
    final lastDay = spec.expectedAt ?? spec.expectedWindow?.to;
    if (firstDay == null || lastDay == null) continue;
    switch (spec.kind) {
      case PlanKind.expense || PlanKind.payable:
        final day = _clampFrom(_dayOf(firstDay), today);
        if (!day.isBefore(generationEnd)) break;
        events.add(
          _Ev(day, 'flow:${spec.id}', remaining, _Kind.expense,
              title: spec.title, isDebt: spec.kind == PlanKind.payable),
        );
      case PlanKind.income || PlanKind.receivable:
        final day = _clampFrom(_dayOf(lastDay), today);
        if (!day.isBefore(generationEnd)) break;
        final planned = _plannedIncomeCents(flow: flow, semantics: semantics);
        if (planned <= 0) break;
        events.add(
          _Ev(day, 'flow:${spec.id}', planned, _Kind.income,
              title: spec.title,
              isReceivable: spec.kind == PlanKind.receivable),
        );
      case PlanKind.transfer:
        break;
    }
  }
}

void _addAccountFlows(
  List<_Ev> events, {
  required PlanningView planning,
  required PlanSemanticsView semantics,
  required Map<String, PlanFunding> fundingById,
  required Set<String> poolAccountIds,
  required DateTime today,
  required DateTime generationEnd,
}) {
  for (final flow in planning.flows) {
    if (!_openStates.contains(flow.state)) continue;
    final spec = flow.spec;
    final remaining = flow.remainingCents;
    if (remaining <= 0) continue;
    final firstDay = spec.expectedAt ?? spec.expectedWindow?.from;
    final lastDay = spec.expectedAt ?? spec.expectedWindow?.to;
    if (firstDay == null || lastDay == null) continue;
    final funding = flow.planId == null ? null : fundingById[flow.planId];
    final accumulates = funding != null && funding.savedCents > 0;
    switch (spec.kind) {
      case PlanKind.expense || PlanKind.payable:
        final day = _clampFrom(_dayOf(firstDay), today);
        if (!day.isBefore(generationEnd)) break;
        events.add(
          _Ev(
            day,
            'flow:${spec.id}',
            remaining,
            accumulates ? _Kind.slotOut : _Kind.expense,
            planId: flow.planId,
            title: spec.title,
            isDebt: spec.kind == PlanKind.payable,
          ),
        );
      case PlanKind.income || PlanKind.receivable:
        final day = _clampFrom(_dayOf(lastDay), today);
        if (!day.isBefore(generationEnd)) break;
        final planned = _plannedIncomeCents(flow: flow, semantics: semantics);
        if (planned <= 0) break;
        events.add(
          _Ev(
            day,
            'flow:${spec.id}',
            planned,
            _Kind.income,
            planId: flow.planId,
            title: spec.title,
            isReceivable: spec.kind == PlanKind.receivable,
          ),
        );
      case PlanKind.transfer:
        final outDay = _clampFrom(_dayOf(firstDay), today);
        final inDay = _clampFrom(_dayOf(lastDay), today);
        final fromInPool = poolAccountIds.contains(spec.fromAccountId);
        final toInPool = poolAccountIds.contains(spec.toAccountId);
        if (fromInPool && !toInPool && outDay.isBefore(generationEnd)) {
          events.add(
            _Ev(
              outDay,
              'flow:${spec.id}:out',
              remaining,
              _Kind.transferOut,
              title: '${spec.title}（转出）',
            ),
          );
        } else if (!fromInPool && toInPool && inDay.isBefore(generationEnd)) {
          events.add(
            _Ev(
              inDay,
              'flow:${spec.id}:in',
              remaining,
              _Kind.transferIn,
              title: '${spec.title}（转入）',
            ),
          );
        }
    }
  }
}

void _addBudgetEvents({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime now,
  BudgetView? budget,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanRecurrenceView recurrenceView,
  required PlanBudgetLifecycleView lifecycle,
  required DateTime today,
  required DateTime generationEnd,
  required List<_Ev> hard,
  required List<_Ev> soft,
}) {
  final budgetPlans = extractBudgetPlans(evidence);
  final activeOutflowIds = <String>{};
  final totalOutflowIds = <String>{};
  for (final plan in budgetPlans) {
    if (today.isBefore(_dayOf(plan.anchorDate))) continue;
    final stop = plan.stoppedFrom;
    if (stop != null && !today.isBefore(stop)) continue;
    final version = plan.versionAt(today);
    if (version.direction != PlanDirection.outflow) continue;
    if (version.endDate != null && !today.isBefore(version.endDate!)) continue;
    activeOutflowIds.add(plan.id);
    if (version.scope == BudgetScope.total) totalOutflowIds.add(plan.id);
  }
  // 旧预算为空时仍要继续处理统一计划树的预算节点。
  final hasTotalOutflow = totalOutflowIds.isNotEmpty;

  final currentEnvelopes = {
    for (final envelope in (budget ??
            deriveBudgetView(
              evidence: evidence,
              ledger: ledger,
              planning: planning,
              at: now,
            ))
        .envelopes)
      envelope.planId: envelope,
  };

  for (final plan in budgetPlans) {
    if (!activeOutflowIds.contains(plan.id)) continue;
    if (hasTotalOutflow && plan.versionAt(today).scope != BudgetScope.total) {
      continue;
    }
    var period = budgetPeriodContaining(
      plan.anchorDate,
      plan.period,
      today,
      interval: plan.periodInterval,
    );
    while (period.start.isBefore(generationEnd)) {
      final stop = plan.stoppedFrom;
      final version = plan.versionAt(period.start);
      final ended =
          version.endDate != null && !period.start.isBefore(version.endDate!);
      final stopped = stop != null && !period.start.isBefore(stop);
      if (ended || stopped || version.direction != PlanDirection.outflow) break;

      final isCurrent = period.contains(today);
      int floorAmount;
      int ceilingAmount;
      final envelope = isCurrent ? currentEnvelopes[plan.id] : null;
      if (envelope != null) {
        final matched = envelope.committedCents + envelope.forecastCents;
        final ceilingLeft =
            envelope.spendableCents - envelope.actualCents - matched;
        ceilingAmount = ceilingLeft > 0 ? ceilingLeft : 0;
        if (version.floorCents == null) {
          floorAmount = ceilingAmount;
        } else {
          final floorLeft =
              version.floorCents! - envelope.actualCents - matched;
          floorAmount = floorLeft > 0 ? floorLeft : 0;
        }
      } else {
        ceilingAmount = version.allocatedCents;
        floorAmount = version.floorCents ?? version.allocatedCents;
      }
      final anchor = isCurrent ? today : period.start;
      if (floorAmount > 0) {
        hard.add(
          _Ev(
            anchor,
            'budget:${plan.id}@${anchor.toIso8601String()}',
            floorAmount,
            _Kind.budgetFloor,
            title: version.scope == BudgetScope.total ? '总预算' : '类目预算',
            isBudget: true,
          ),
        );
      }
      if (ceilingAmount > 0) {
        soft.add(
          _Ev(
            anchor,
            'budget:${plan.id}@${anchor.toIso8601String()}',
            ceilingAmount,
            _Kind.budgetFloor,
            title: version.scope == BudgetScope.total ? '总预算' : '类目预算',
            isBudget: true,
          ),
        );
      }
      period = budgetPeriodContaining(
        plan.anchorDate,
        plan.period,
        period.end,
        interval: plan.periodInterval,
      );
    }
  }
  _addUnifiedBudgetEvents(
    budget: budget,
    tree: tree,
    semantics: semantics,
    recurrenceView: recurrenceView,
    lifecycle: lifecycle,
    categories: ledger.categories,
    today: today,
    generationEnd: generationEnd,
    hard: hard,
    soft: soft,
  );
}

/// 把统一计划预算树（PlanBudgetNode + PlanSemantics + 周期规则）的预算占位
/// 加入可支配曲线。已物化的根节点按当前信封扣掉实际与已匹配计划；尚未物化
/// 的周期预算期次按规则版本生成未来占位，规则停止后不再产生。
void _addUnifiedBudgetEvents({
  required BudgetView? budget,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanRecurrenceView recurrenceView,
  required PlanBudgetLifecycleView lifecycle,
  required CategoryTree categories,
  required DateTime today,
  required DateTime generationEnd,
  required List<_Ev> hard,
  required List<_Ev> soft,
}) {
  final envelopesById = <String, BudgetEnvelope>{
    for (final envelope in budget?.envelopes ?? const <BudgetEnvelope>[])
      envelope.planId: envelope,
  };
  final handledStarts = <String, Set<DateTime>>{};
  for (final entry in recurrenceView.occurrences.entries) {
    final starts = handledStarts.putIfAbsent(entry.key, () => <DateTime>{});
    for (final occurrence in entry.value) {
      starts.add(planBudgetDay(occurrence.period.start));
    }
  }

  /// 预算节点周期里已经算进预算的占位：自己子树里的明细 / 子计划，加上按方向与
  /// 类目 / 范围匹配到的独立占位计划（周期收支期次、一次性明细等）。未物化的
  /// 未来周期不会有结算记录，按节点自己负责的额度计。
  int matchedInPeriod(PlanBudgetNode root) {
    final periodEnd = root.period.end;
    final matched = budgetPlanMatchedCommitments(
      tree: tree,
      semantics: semantics,
      node: root,
      remainingOf: (child) => tree.ownAmountAt(child.id),
      categories: categories,
      closedNodeIds: lifecycle.closedNodeIds,
      periodEndExclusive: periodEnd == null
          ? null
          : DateTime(periodEnd.year, periodEnd.month, periodEnd.day + 1),
    );
    return matched.committed + matched.forecast;
  }

  void addPair({
    required DateTime anchor,
    required String id,
    required int amountCents,
    required String title,
  }) {
    if (amountCents <= 0) return;
    hard.add(
      _Ev(
        anchor,
        id,
        amountCents,
        _Kind.budgetFloor,
        title: title,
        isBudget: true,
      ),
    );
    soft.add(
      _Ev(
        anchor,
        id,
        amountCents,
        _Kind.budgetFloor,
        title: title,
        isBudget: true,
      ),
    );
  }

  // 已物化的统一预算根节点（含周期已物化的期次）。
  for (final node in tree.nodes) {
    if (node.parentId != null) continue;
    if (node.direction != PlanBudgetDirection.outflow) continue;
    final policy = semantics.of(node.id);
    if ((policy?.usage ?? PlanUsage.budget) != PlanUsage.budget) continue;
    if (!lifecycle.isActive(tree, node.id)) continue;
    final period = node.period;
    if (period.end != null && period.end!.isBefore(today)) continue;
    if (period.start.isAfter(generationEnd)) continue;
    final isCurrent = period.containsDay(today);
    final envelope = isCurrent ? envelopesById[node.id] : null;
    final int amount;
    if (envelope != null) {
      final matched = envelope.committedCents + envelope.forecastCents;
      final left = envelope.spendableCents - envelope.actualCents - matched;
      amount = left > 0 ? left : 0;
    } else {
      final left = node.amountCents - matchedInPeriod(node);
      amount = left > 0 ? left : 0;
    }
    final anchor = isCurrent ? today : period.start;
    if (!anchor.isBefore(generationEnd)) continue;
    addPair(
      anchor: anchor,
      id: 'budget:${node.id}@${anchor.toIso8601String()}',
      amountCents: amount,
      title: node.title.isEmpty ? '预算' : node.title,
    );
  }

  // 周期预算规则未来尚未物化的期次。
  for (final rule in recurrenceView.activeRules) {
    if (rule.direction != PlanBudgetDirection.outflow) continue;
    if (rule.defaults.usage != PlanUsage.budget) continue;
    final handled = handledStarts[rule.id] ?? const <DateTime>{};
    for (final slot in planRecurrenceSlots(rule, generationEnd)) {
      final start = planBudgetDay(slot.period.start);
      if (handled.contains(start)) continue;
      if (recurrenceView.isStoppedOn(rule.id, start)) continue;
      final version = recurrenceView.versionAt(rule.id, start);
      if (version == null) continue;
      final isCurrent = slot.period.containsDay(today);
      final anchor = isCurrent ? today : start;
      if (anchor.isBefore(today)) continue;
      if (!anchor.isBefore(generationEnd)) continue;
      addPair(
        anchor: anchor,
        id: 'budget:rule:${rule.id}@${slot.key}',
        amountCents: version.amountCents,
        title: version.title.isEmpty ? '预算' : version.title,
      );
    }
  }
}

void _addSavingEvents(
  List<_Ev> events, {
  required PlanView? planView,
  required PlanningView planning,
  required Map<String, PlanFunding> fundingById,
  required DateTime today,
  required DateTime generationEnd,
  required List<SpendingSavingHint> hints,
}) {
  for (final funding in planning.fundings) {
    final plan =
        planView?.summaryById(funding.planId)?.plan ??
        planning.planById(funding.planId);
    if (plan == null) continue;
    final periodic = plan.spec.periodicSaveCents;
    if (periodic == null) {
      // 只有截止日、没填每月留存：系统反推的月留只提示，不进可支配。
      if (funding.deadline != null && funding.monthlyContributionCents > 0) {
        hints.add(
          SpendingSavingHint(
            planTitle: plan.spec.title,
            monthlyCents: funding.monthlyContributionCents,
          ),
        );
      }
      continue;
    }
    var remaining =
        funding.needCents - funding.savedCents - funding.expectedExternalCents;
    if (remaining <= 0) continue;
    final start = funding.savingStart.isBefore(today)
        ? today
        : funding.savingStart;
    final deadline = funding.deadline;
    for (var index = 0; index < 600 && remaining > 0; index++) {
      final day = addClampedMonths(start, index);
      if (deadline != null && day.isAfter(deadline)) break;
      if (!day.isBefore(generationEnd)) break;
      final amount = periodic < remaining ? periodic : remaining;
      events.add(
        _Ev(
          day,
          'saving:${funding.planId}@${day.toIso8601String()}',
          amount,
          _Kind.saving,
          planId: funding.planId,
          title: '${plan.spec.title} · 每月留存',
        ),
      );
      remaining -= amount;
    }
  }
}

// ---------------------------------------------------------------- 曲线行走

final class _Walk {
  _Walk(this.minCents, this.firstNegativeDay, this.dayEndBalance);

  final int minCents;
  final DateTime? firstNegativeDay;
  final Map<DateTime, int> dayEndBalance;
}

_Walk _walk(
  List<_Ev> events,
  int startingPool,
  Map<String, PlanFunding> fundingById,
) {
  final slots = <String, int>{
    for (final entry in fundingById.entries) entry.key: entry.value.savedCents,
  };
  var running = startingPool;
  var minCents = startingPool;
  DateTime? firstNegativeDay;
  final dayEndBalance = <DateTime, int>{};

  for (final event in events) {
    switch (event.kind) {
      case _Kind.slotOut:
        final planId = event.planId;
        final slot = planId == null ? 0 : (slots[planId] ?? 0);
        final fromSlot = event.cents < slot ? event.cents : slot;
        if (planId != null) slots[planId] = slot - fromSlot;
        running -= event.cents - fromSlot;
      case _Kind.saving:
        final planId = event.planId;
        running -= event.cents;
        if (planId != null) {
          slots[planId] = (slots[planId] ?? 0) + event.cents;
        }
      case _Kind.expense:
      case _Kind.budgetFloor:
      case _Kind.transferOut:
        running -= event.cents;
      case _Kind.income:
      case _Kind.transferIn:
        running += event.cents;
    }
    if (running < minCents) minCents = running;
    if (running < 0 && firstNegativeDay == null) firstNegativeDay = event.day;
    dayEndBalance[event.day] = running;
  }
  return _Walk(minCents, firstNegativeDay, dayEndBalance);
}

DateTime _clampFrom(DateTime day, DateTime today) =>
    day.isBefore(today) ? today : day;
