import 'dart:async';

import '../../core/clock.dart';
import '../../domain/derive_spending_plan.dart';
import '../../domain/model/spending_plan_view.dart';
import '../../domain/derive.dart';
import '../../domain/derive_budget.dart';
import '../../domain/derive_cash_timeline.dart';
import '../../domain/derive_plan.dart';
import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_funding.dart';
import '../../domain/derive_internal_loan.dart';
import '../../domain/derive_plan_migration.dart';
import '../../domain/derive_plan_saving.dart';
import '../../domain/derive_plan_semantics.dart';
import '../../domain/derive_plan_recurrence.dart';
import '../../domain/derive_planning.dart';
import '../../domain/derive_rolling_forecast.dart';
import '../../domain/derive_spending_guidance.dart';
import '../../domain/derive_smart_repayment_plans.dart';
import '../../domain/fold.dart';
import '../../domain/forecast.dart';
import '../../domain/funding_allocation_effects.dart';
import '../../domain/model/evidence.dart';
import '../../domain/model/funding_allocation.dart';
import '../../domain/model/budget_transfer.dart';
import '../../domain/model/budget_view.dart';
import '../../domain/model/cash_timeline.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_saving.dart';
import '../../domain/model/plan_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_budget_lifecycle.dart';
import '../../domain/model/internal_loan.dart';
import '../../domain/model/plan_migration.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/plan_recurrence.dart';
import '../queries/projection_queries.dart';
import '../../domain/projection/ledger_projection.dart';
import '../../domain/model/planning_view.dart';
import '../../domain/model/spending_guidance.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../../domain/plan_budget_history.dart' as plan_history;
import '../../domain/plan_budget_compatibility.dart';
import '../../domain/plan_goal_compatibility.dart';
import '../../domain/plan_planning_compatibility.dart';
import '../../ports/ledger_store.dart';
import '../../ports/projection_store.dart';

/// 一次写入里可用的上下文。append 接收构造闭包，
/// 保证 op 的 id 与时间只能来自注入的 Clock / IdGen。
final class LedgerTx {
  LedgerTx({
    required this.evidence,
    required this.view,
    required this.projection,
    required this.base,
    required this.deviceId,
  });

  final Evidence evidence;
  final LedgerView view;
  final LedgerStateProjection projection;
  final int base;
  final String deviceId;
  final List<Op Function(String id, DateTime now)> _builders = [];

  List<Op Function(String id, DateTime now)> get builders =>
      List.unmodifiable(_builders);

  void append(Op Function(String id, DateTime now) build) {
    _builders.add(build);
  }
}

final class SessionRejected implements Exception {
  const SessionRejected(this.currentVersion);

  final int currentVersion;

  @override
  String toString() => 'SessionRejected: 版本冲突（当前 $currentVersion）';
}

/// 唯一写入口：所有变更串行执行，同一时刻只有一个写者。
final class LedgerSession {
  LedgerSession({
    required this._store,
    required this._clock,
    required this._idGen,
    required this._deviceId,
    DerivationConfig? config,
    this._projectionStore,
    this.repaymentRuleRegistry = const StatementCutoffRegistry(),
  }) : _config = config ?? const DerivationConfig();

  final LedgerStore _store;
  final ProjectionStore? _projectionStore;
  final Clock _clock;
  final IdGen _idGen;
  final String _deviceId;
  final StatementCutoffRegistry repaymentRuleRegistry;
  DerivationConfig _config;

  Evidence _evidence = Evidence.empty();
  LedgerView _view = LedgerView.empty();
  PlanningView _planning = PlanningView.empty;
  PlanBudgetView _planBudget = derivePlanBudgetView(Evidence.empty());
  PlanFundingView _planFunding = derivePlanFundingView(Evidence.empty());
  LedgerStateProjection _projection = LedgerStateProjection.empty();
  int _appliedSeq = 0;
  Future<void> _tail = Future.value();

  Evidence get evidence => _evidence;

  LedgerView get view => _view;

  SmartRepaymentPlanView get smartRepaymentPlans =>
      deriveSmartRepaymentPlanView(
        evidence: _evidence,
        ledger: _view,
        now: now,
        registry: repaymentRuleRegistry,
      );

  /// 目标账户的存入明细账；已攒金额由明细合计得出，关联了实际流水的按流水金额算。
  PlanSavingLedger get planSavingLedger => derivePlanSavingLedger(
    _evidence,
    planSemantics,
    linkedAmounts: {
      for (final txn in _view.txnsOf()) txn.id: txn.amountCents,
    },
  );

  PlanningView get planning => compatiblePlanningView(
    legacy: _planning,
    tree: planBudgetView,
    semantics: planSemantics,
    funding: planFunding,
    ledger: planSavingLedger,
    now: now,
    migratedFlowIds: _migratedFlowIds,
    migratedRuleIds: _migratedRuleIds,
    closedNodeIds: planBudgetLifecycleOn(now).closedNodeIds,
    pausedPlanIds: _planning.pausedPlans,
    deletedPlanIds: _planning.deletedPlans,
  );

  List<AllocationState> get fundingAllocationStates =>
      List.unmodifiable(extractFundingAllocationStates(_evidence.decisions));

  List<FundingAllocation> get fundingAllocations => List.unmodifiable([
    for (final state in fundingAllocationStates) state.allocation,
  ]);

  BudgetView get budgetNow => compatibleBudgetView(
    legacy: legacyBudgetNow,
    tree: planBudgetView,
    semantics: planSemantics,
    funding: planFunding,
    from: now,
    to: DateTime(now.year, now.month, now.day + 1),
    now: now,
    migratedBudgetSourceIds: _migratedBudgetSourceIds,
    closedNodeIds: planBudgetLifecycleOn(now).closedNodeIds,
    recurrence: planRecurrences,
    transfers: budgetTransfers,
    borrows: _view.borrows,
    categories: _view.categories,
  );

  BudgetView get legacyBudgetNow => deriveBudgetView(
    evidence: _evidence,
    ledger: _view,
    planning: _planning,
    at: now,
  );

  SpendingGuidance get spendingGuidance => deriveSpendingGuidance(
    evidence: _evidence,
    ledger: _view,
    planning: planning,
    budget: budgetNow,
    accountTrackingEnabled: _config.accountTrackingEnabled,
    at: now,
  );

  FinancialTimeline cashTimeline({required DateTime end}) => deriveCashTimeline(
    evidence: _evidence,
    ledger: _view,
    planning: planning,
    budget: budgetNow,
    accountTrackingEnabled: _config.accountTrackingEnabled,
    now: now,
    end: end,
  );

  PlanView get planView {
    final derived = derivePlanView(
      ledger: _view,
      planning: _planning,
      now: now,
    );
    final migratedPlanIds = {
      for (final link in planMigration.links)
        if (link.isSettled && link.sourceKind == LegacyPlanSourceKind.plan)
          link.sourceId,
    };
    final filtered = migratedPlanIds.isEmpty
        ? derived
        : PlanView(
            summaries: [
              for (final summary in derived.summaries)
                if (!migratedPlanIds.contains(summary.plan.id)) summary,
            ],
            allSummaries: [
              for (final summary in derived.allSummaries)
                if (!migratedPlanIds.contains(summary.plan.id)) summary,
            ],
          );
    return compatibleGoalPlanView(
      legacy: filtered,
      tree: planBudgetView,
      semantics: planSemantics,
      funding: planFunding,
      ledger: planSavingLedger,
      lifecycle: planBudgetLifecycleOn(now),
      now: now,
      pausedPlanIds: _planning.pausedPlans,
      deletedPlanIds: _planning.deletedPlans,
    );
  }

  PlanBudgetView get planBudgetView => _planBudget;

  /// 核心业务实体状态投影：流水生命周期、计划生命周期与计划结算。
  LedgerStateProjection get projection => _projection;

  ProjectionQueries get projectionQueries => ProjectionQueries(_projection);

  PlanBudgetView planBudgetViewOn(DateTime day) =>
      derivePlanBudgetViewOn(_evidence, day);

  PlanBudgetLifecycleView planBudgetLifecycleOn(DateTime day) =>
      derivePlanBudgetLifecycleView(evidence: _evidence, day: day);

  PlanBudgetDayView planBudgetDay(DateTime day) =>
      derivePlanBudgetDayView(evidence: _evidence, day: day);

  List<plan_history.PlanBudgetHistoryEntry> planBudgetHistory(String nodeId) =>
      plan_history.planBudgetHistory(_evidence, nodeId);

  PlanSemanticsView get planSemantics => derivePlanSemantics(_evidence);

  PlanRecurrenceView get planRecurrences => derivePlanRecurrenceView(_evidence);

  PlanFundingView get planFunding => _planFunding;

  InternalLoanView get internalLoans => deriveInternalLoanView(_evidence);

  PlanMigrationView get planMigration => derivePlanMigration(_evidence);

  /// 联合规划视图：日常消费预算（特殊规划）与专项目标平级呈现。
  List<UnifiedPlanItem> get unifiedPlans => List.unmodifiable([
    for (final envelope in budgetNow.envelopes) RoutineBudgetPlanItem(envelope),
    for (final summary in planView.summaries) SpecialPlanItem(summary),
  ]);

  /// 时间区间采用左闭右开口径；展开所有相交的预算周期。
  BudgetView budgetForRange(DateTime start, DateTime end) =>
      compatibleBudgetView(
        legacy: deriveBudgetViewForRange(
          evidence: _evidence,
          ledger: _view,
          planning: _planning,
          start: start,
          end: end,
          at: now,
        ),
        tree: planBudgetViewOn(start),
        semantics: planSemantics,
        funding: planFunding,
        from: start,
        to: end,
        now: now,
        migratedBudgetSourceIds: _migratedBudgetSourceIds,
        closedNodeIds: planBudgetLifecycleOn(now).closedNodeIds,
        recurrence: planRecurrences,
        transfers: budgetTransfers,
        borrows: _view.borrows,
        categories: _view.categories,
      );

  // 已迁移或已丢弃的旧来源都不再被兼容视图读取。
  Set<String> get _migratedBudgetSourceIds => {
    for (final link in planMigration.links)
      if (link.isSettled && link.sourceKind == LegacyPlanSourceKind.budget)
        link.sourceId,
  };

  Set<String> get _migratedFlowIds => {
    for (final link in planMigration.links)
      if (link.isSettled && link.sourceKind == LegacyPlanSourceKind.futureFlow)
        link.sourceId,
  };

  Set<String> get _migratedRuleIds => {
    for (final link in planMigration.links)
      if (link.isSettled &&
          link.sourceKind == LegacyPlanSourceKind.recurringRule)
        link.sourceId,
  };

  /// 未经过兼容层的旧规划视图。迁移只读它，避免把统一节点当成旧流水再迁一次。
  PlanningView get legacyPlanning => _planning;

  /// 所有预算调拨记录，含 transfer 与 borrow。
  BudgetTransferView get budgetTransfers => extractBudgetTransfers(_evidence);

  DerivationConfig get config => _config;

  DateTime get now => _clock.now();

  ForecastView forecast(DateTime from, DateTime to) =>
      deriveForecast(ledger: _view, planning: _planning, from: from, to: to);

  /// 滚动预测：从今天起向前看 [days] 天，随今天推进，不在月底截断。
  RollingForecastView rollingForecast({required int days, DateTime? from}) =>
      deriveRollingForecast(
        evidence: _evidence,
        ledger: _view,
        planning: _planning,
        now: now,
        days: days,
        accountTrackingEnabled: _config.accountTrackingEnabled,
        windowStart: from,
      );

  /// 规划页的支出规划：可支配起点、最多可支出与关键节点。
  SpendingPlanView spendingPlan({
    String? planId,
    required DateTime rangeStart,
    required DateTime rangeEnd,
    List<SpendingPlanDraft> drafts = const [],
    Map<String, int> amountOverrides = const {},
  }) => deriveSpendingPlan(
    evidence: _evidence,
    ledger: _view,
    planning: planning,
    now: now,
    accountTrackingEnabled: _config.accountTrackingEnabled,
    planView: planView,
    budget: budgetNow,
    planBudgetTree: planBudgetView,
    planSemantics: planSemantics,
    recurrence: planRecurrences,
    scopePlanId: planId,
    rangeStart: rangeStart,
    rangeEnd: rangeEnd,
    drafts: drafts,
    amountOverrides: amountOverrides,
  );

  /// 应用默认账户变了之后重跑派生：未读流水要按新的默认账户显示。
  Future<void> setAppDefaults(Map<String, String> defaults) async {
    _config = _config.copyWith(
      appDefaultAccounts: Map<String, String>.unmodifiable(defaults),
    );
    await reload();
  }

  /// 初始化导入开始 / 结束时切换派生口径：导入中不报「整天无流水」。
  Future<void> setHistoryImportInProgress(bool value) async {
    if (_config.historyImportInProgress == value) return;
    _config = _config.copyWith(historyImportInProgress: value);
    await reload();
  }

  Future<void> setAccountTrackingEnabled(bool enabled) async {
    if (_config.accountTrackingEnabled == enabled) return;
    _config = _config.copyWith(accountTrackingEnabled: enabled);
    await reload();
  }

  Future<void> load() async {
    final ops = await _store.readAll();
    _evidence = fold(ops);
    _appliedSeq = await _store.version();
    await _rebuildViews();
  }

  /// 调试用：重新读全部 op 并重跑派生。规则改了之后不必重启，就能让历史
  /// 流水按新规则重算；与写入串行，避免读到写了一半的状态。
  Future<void> reload() async {
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    await previous;
    try {
      final ops = await _store.readAll();
      _evidence = fold(ops);
      _appliedSeq = await _store.version();
      _rebuildViews();
    } finally {
      gate.complete();
    }
  }

  /// 在写入锁内把整份日志交给 [transform] 重写，并重跑派生。
  /// 只用于保留期清理这类原地脱敏；op 数量必须保持不变。
  Future<void> rewriteStore(List<Op> Function(List<Op> ops) transform) async {
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    await previous;
    try {
      final before = await _store.readAll();
      final after = transform(before);
      if (after.length != before.length) {
        throw StateError('重写后的 op 数量必须与原日志一致');
      }
      await _store.rewrite(after);
      _evidence = fold(after);
      _appliedSeq = await _store.version();
      _rebuildViews();
    } finally {
      gate.complete();
    }
  }

  Future<T> run<T>(Future<T> Function(LedgerTx tx) body) async {
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    await previous;

    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final base = await _store.version();
        final tx = LedgerTx(
          evidence: _evidence,
          view: _view,
          projection: _projection,
          base: base,
          deviceId: _deviceId,
        );
        final executed = await body(tx);

        final ops = tx.builders
            .map((build) => build(_idGen.newId(), _clock.now()))
            .toList();

        if (ops.isEmpty) return executed;

        final result = await _store.append(ops, base: base);
        switch (result) {
          case AppendAccepted():
            await load();
            return executed;
          case AppendRejected():
            if (attempt == 1) throw SessionRejected(result.currentVersion);
            await load();
        }
      }
      throw StateError('unreachable');
    } finally {
      gate.complete();
    }
  }

  Future<void> _rebuildViews({bool restoreProjection = true}) async {
    final now = _clock.now();
    _view = derive(_evidence, _config);
    _planning = derivePlanning(
      _evidence,
      now: now,
      pastMonths: _config.planningPastMonths,
      aheadMonths: _config.planningAheadMonths,
    );
    _planBudget = derivePlanBudgetView(_evidence);
    _planFunding = derivePlanFundingView(_evidence);
    final deletedTxns = <String, DateTime>{};
    final revokedSettlements = <String>{};
    for (final op in _evidence.decisions) {
      switch (op) {
        case TxnDeleted(:final txnId):
          deletedTxns[txnId] = op.recordedAt;
        case TxnRestored(:final txnId):
          deletedTxns.remove(txnId);
        case PlanFundingSettlementRevoked(:final settlementId):
          revokedSettlements.add(settlementId);
        default:
          break;
      }
    }
    final persisted = restoreProjection ? await _projectionStore?.load() : null;
    if (persisted != null &&
        persisted.metadata.appliedOpSeq == _appliedSeq &&
        persisted.metadata.projectionVersion ==
            LedgerStateProjection.projectionVersion) {
      _projection = persisted;
      return;
    }
    _projection = LedgerStateProjection.seed(
      ledger: _view,
      plans: _planBudget.nodes,
      settlements: _evidence.decisions
          .whereType<PlanFundingSettlementConfirmed>()
          .map((op) => op.settlement),
      deletedTxns: deletedTxns,
      closedPlanIds: planBudgetLifecycleOn(now).closedNodeIds,
      revokedSettlementIds: revokedSettlements,
      appliedOpSeq: _appliedSeq,
    );
    await _projectionStore?.save(_projection);
  }
}
