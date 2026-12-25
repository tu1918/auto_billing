import '../model/draft.dart';
import '../model/ledger_view.dart';
import '../model/op.dart';
import '../model/plan_budget.dart';
import '../model/plan_funding.dart';

enum ProjectionEntityStatus { active, deleted, merged, closed, revoked }

/// 流水读模型的当前状态。字段是核算和列表查询最常用的一部分；
/// 完整流水仍以 `LedgerView` / Evidence 为准，后续逐域迁移。
final class ProjectedTxn {
  const ProjectedTxn({
    required this.id,
    required this.accountId,
    required this.amountCents,
    required this.direction,
    required this.flow,
    required this.status,
    required this.occurredAt,
    required this.recordedAt,
    required this.lifecycle,
    this.deletedAt,
    this.survivorTxnId,
  });

  final String id;
  final String? accountId;
  final int amountCents;
  final Direction direction;
  final FlowKind flow;
  final TxnStatus status;
  final DateTime occurredAt;
  final DateTime recordedAt;
  final ProjectionEntityStatus lifecycle;
  final DateTime? deletedAt;
  final String? survivorTxnId;

  bool get isActive => lifecycle == ProjectionEntityStatus.active;

  ProjectedTxn withLifecycle(
    ProjectionEntityStatus value, {
    DateTime? at,
    String? survivorTxnId,
  }) => ProjectedTxn(
    id: id,
    accountId: accountId,
    amountCents: amountCents,
    direction: direction,
    flow: flow,
    status: status,
    occurredAt: occurredAt,
    recordedAt: recordedAt,
    lifecycle: value,
    deletedAt: value == ProjectionEntityStatus.deleted
        ? at ?? deletedAt
        : null,
    survivorTxnId: value == ProjectionEntityStatus.merged
        ? survivorTxnId ?? this.survivorTxnId
        : survivorTxnId,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    if (accountId != null) 'accountId': accountId,
    'amountCents': amountCents,
    'direction': direction.name,
    'flow': flow.name,
    'status': status.name,
    'occurredAt': occurredAt.toIso8601String(),
    'recordedAt': recordedAt.toIso8601String(),
    'lifecycle': lifecycle.name,
    if (deletedAt != null) 'deletedAt': deletedAt!.toIso8601String(),
    if (survivorTxnId != null) 'survivorTxnId': survivorTxnId,
  };

  factory ProjectedTxn.fromJson(Map<String, Object?> json) => ProjectedTxn(
    id: json['id']! as String,
    accountId: json['accountId'] as String?,
    amountCents: json['amountCents']! as int,
    direction: Direction.values.byName(json['direction']! as String),
    flow: FlowKind.values.byName(json['flow']! as String),
    status: TxnStatus.values.byName(json['status']! as String),
    occurredAt: DateTime.parse(json['occurredAt']! as String),
    recordedAt: DateTime.parse(json['recordedAt']! as String),
    lifecycle: ProjectionEntityStatus.values.byName(json['lifecycle']! as String),
    deletedAt: switch (json['deletedAt']) {
      final String value => DateTime.parse(value),
      _ => null,
    },
    survivorTxnId: json['survivorTxnId'] as String?,
  );
}

/// 计划预算节点的当前状态。
final class ProjectedPlan {
  const ProjectedPlan({
    required this.id,
    required this.parentId,
    required this.title,
    required this.direction,
    required this.amountCents,
    required this.periodStart,
    required this.periodEnd,
    required this.lifecycle,
  });

  final String id;
  final String? parentId;
  final String title;
  final PlanBudgetDirection direction;
  final int amountCents;
  final DateTime periodStart;

  /// 计划最后一天；空 = 不设结束日。
  final DateTime? periodEnd;
  final ProjectionEntityStatus lifecycle;

  bool get isActive => lifecycle == ProjectionEntityStatus.active;

  ProjectedPlan copyWith({
    String? parentId,
    String? title,
    PlanBudgetDirection? direction,
    int? amountCents,
    DateTime? periodStart,
    DateTime? periodEnd,
    ProjectionEntityStatus? lifecycle,
  }) => ProjectedPlan(
    id: id,
    parentId: parentId ?? this.parentId,
    title: title ?? this.title,
    direction: direction ?? this.direction,
    amountCents: amountCents ?? this.amountCents,
    periodStart: periodStart ?? this.periodStart,
    periodEnd: periodEnd ?? this.periodEnd,
    lifecycle: lifecycle ?? this.lifecycle,
  );

  /// 用修订后的计划节点覆盖当前值；[periodEnd] 为空时要把原来的结束日清掉，
  /// 不能沿用 [copyWith] 的「空 = 不变」。
  ProjectedPlan withPeriod({
    required String? parentId,
    required String title,
    required PlanBudgetDirection direction,
    required int amountCents,
    required DateTime periodStart,
    required DateTime? periodEnd,
  }) => ProjectedPlan(
    id: id,
    parentId: parentId,
    title: title,
    direction: direction,
    amountCents: amountCents,
    periodStart: periodStart,
    periodEnd: periodEnd,
    lifecycle: lifecycle,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    if (parentId != null) 'parentId': parentId,
    'title': title,
    'direction': direction.name,
    'amountCents': amountCents,
    'periodStart': periodStart.toIso8601String(),
    if (periodEnd != null) 'periodEnd': periodEnd!.toIso8601String(),
    'lifecycle': lifecycle.name,
  };

  factory ProjectedPlan.fromJson(Map<String, Object?> json) => ProjectedPlan(
    id: json['id']! as String,
    parentId: json['parentId'] as String?,
    title: json['title']! as String,
    direction: PlanBudgetDirection.values.byName(json['direction']! as String),
    amountCents: json['amountCents']! as int,
    periodStart: DateTime.parse(json['periodStart']! as String),
    periodEnd: json['periodEnd'] == null
        ? null
        : DateTime.parse(json['periodEnd']! as String),
    lifecycle: ProjectionEntityStatus.values.byName(json['lifecycle']! as String),
  );
}

/// 计划结算的当前状态。有效金额由读模型按关联流水生命周期计算。
final class ProjectedPlanSettlement {
  const ProjectedPlanSettlement({
    required this.id,
    required this.nodeId,
    required this.txnId,
    required this.amountCents,
    required this.kind,
    required this.occurredAt,
    required this.recordedAt,
    required this.status,
    this.path = const [],
  });

  final String id;
  final String nodeId;
  final String txnId;
  final List<String> path;
  final int amountCents;
  final PlanSettlementKind kind;
  final DateTime occurredAt;
  final DateTime recordedAt;
  final ProjectionEntityStatus status;

  bool get isActive => status == ProjectionEntityStatus.active;

  ProjectedPlanSettlement revoked(DateTime at) => ProjectedPlanSettlement(
    id: id,
    nodeId: nodeId,
    txnId: txnId,
    amountCents: amountCents,
    kind: kind,
    occurredAt: occurredAt,
    recordedAt: at,
    status: ProjectionEntityStatus.revoked,
    path: path,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'nodeId': nodeId,
    'txnId': txnId,
    'amountCents': amountCents,
    'kind': kind.name,
    'occurredAt': occurredAt.toIso8601String(),
    'recordedAt': recordedAt.toIso8601String(),
    'status': status.name,
    if (path.isNotEmpty) 'path': path,
  };

  factory ProjectedPlanSettlement.fromJson(Map<String, Object?> json) =>
      ProjectedPlanSettlement(
        id: json['id']! as String,
        nodeId: json['nodeId']! as String,
        txnId: json['txnId']! as String,
        amountCents: json['amountCents']! as int,
        kind: PlanSettlementKind.values.byName(json['kind']! as String),
        occurredAt: DateTime.parse(json['occurredAt']! as String),
        recordedAt: DateTime.parse(json['recordedAt']! as String),
        status: ProjectionEntityStatus.values.byName(json['status']! as String),
        path: (json['path'] as List?)?.cast<String>() ?? const <String>[],
      );
}

final class ProjectionMetadata {
  const ProjectionMetadata({
    required this.appliedOpSeq,
    required this.projectionVersion,
  });

  final int appliedOpSeq;
  final int projectionVersion;

  ProjectionMetadata copyWith({int? appliedOpSeq, int? projectionVersion}) =>
      ProjectionMetadata(
        appliedOpSeq: appliedOpSeq ?? this.appliedOpSeq,
        projectionVersion: projectionVersion ?? this.projectionVersion,
      );

  Map<String, Object?> toJson() => {
    'appliedOpSeq': appliedOpSeq,
    'projectionVersion': projectionVersion,
  };

  factory ProjectionMetadata.fromJson(Map<String, Object?> json) =>
      ProjectionMetadata(
        appliedOpSeq: json['appliedOpSeq']! as int,
        projectionVersion: json['projectionVersion']! as int,
      );
}

/// 一批事件应用后的目标核心投影。
///
/// SQLite writer 可以据此原子替换或更新读模型；该类型只包含领域对象，
/// 不携带任何 SQLite 依赖。
final class LedgerProjectionBatch {
  const LedgerProjectionBatch({required this.projection});

  final LedgerStateProjection projection;

  int get appliedOpSeq => projection.metadata.appliedOpSeq;
}

/// 核心状态投影：流水生命周期、计划生命周期和计划结算。
final class LedgerStateProjection {
  LedgerStateProjection._(
    this._txns,
    this._plans,
    this._settlements,
    this.metadata,
  );

  final Map<String, ProjectedTxn> _txns;
  final Map<String, ProjectedPlan> _plans;
  final Map<String, ProjectedPlanSettlement> _settlements;
  ProjectionMetadata metadata;

  /// 持久化读模型的语义版本，而不是 SQLite 物理 `schema_version`。
  ///
  /// 当字段口径、增量状态机或投影规则发生不兼容变化时递增；启动时版本
  /// 不一致会触发从权威事件全量重建，而不是尝试信任旧投影。
  static const int projectionVersion = 1;

  factory LedgerStateProjection.empty({int appliedOpSeq = 0}) =>
      LedgerStateProjection._(
        {},
        {},
        {},
        ProjectionMetadata(
          appliedOpSeq: appliedOpSeq,
          projectionVersion: projectionVersion,
        ),
      );

  /// 从现有派生结果播种核心实体，再由 [apply] 接收后续增量。
  factory LedgerStateProjection.seed({
    required LedgerView ledger,
    required Iterable<PlanBudgetNode> plans,
    required Iterable<PlanSettlementConfirmed> settlements,
    required Map<String, DateTime> deletedTxns,
    Set<String> closedPlanIds = const {},
    Set<String> revokedSettlementIds = const {},
    Iterable<PlanBudgetNode> planHistory = const [],
    int appliedOpSeq = 0,
  }) {
    final plansById = {for (final plan in plans) plan.id: plan};
    final historyById = {
      for (final plan in planHistory) plan.id: plan,
      ...plansById,
    };
    List<String> pathOf(PlanSettlementConfirmed settlement) {
      if (settlement.path.isNotEmpty) return settlement.path;
      final path = <String>[];
      var current = plansById[settlement.nodeId];
      while (current != null) {
        path.add(current.id);
        current = current.parentId == null ? null : plansById[current.parentId!];
      }
      return path;
    }

    final txns = <String, ProjectedTxn>{
      for (final txn in ledger.txnsOf())
        txn.id: ProjectedTxn(
          id: txn.id,
          accountId: txn.accountId,
          amountCents: txn.amountCents,
          direction: txn.direction,
          flow: txn.flow,
          status: txn.status,
          occurredAt: txn.occurredAt,
          recordedAt: txn.occurredAt,
          lifecycle: ProjectionEntityStatus.active,
        ),
      for (final txn in ledger.deletedTxns)
        txn.id: ProjectedTxn(
          id: txn.id,
          accountId: txn.accountId,
          amountCents: txn.amountCents,
          direction: txn.direction,
          flow: txn.flow,
          status: txn.status,
          occurredAt: txn.occurredAt,
          recordedAt: txn.occurredAt,
          lifecycle: ProjectionEntityStatus.active,
        ),
    };
    for (final entry in deletedTxns.entries) {
      final txn =
          txns[entry.key] ??
          ProjectedTxn(
            id: entry.key,
            accountId: null,
            amountCents: 0,
            direction: Direction.outflow,
            flow: FlowKind.excluded,
            status: TxnStatus.ok,
            occurredAt: entry.value,
            recordedAt: entry.value,
            lifecycle: ProjectionEntityStatus.active,
          );
      txns[entry.key] = txn.withLifecycle(
        ProjectionEntityStatus.deleted,
        at: entry.value,
      );
    }
    final projectedPlans = <String, ProjectedPlan>{
      for (final plan in plans)
        plan.id: ProjectedPlan(
          id: plan.id,
          parentId: plan.parentId,
          title: plan.title,
          direction: plan.direction,
          amountCents: plan.amountCents,
          periodStart: plan.period.start,
          periodEnd: plan.period.end,
          lifecycle: closedPlanIds.contains(plan.id)
              ? ProjectionEntityStatus.closed
              : ProjectionEntityStatus.active,
        ),
    };

    // 历史结算可能引用已不在当前视图里的实体（例如解析版本变化后旧流水
    // 消失，或计划被物理删除）。用非活跃占位实体保留引用完整性，不能让
    // 正规化表的外键写入失败，也不能把占位实体当成当前有效数据。
    for (final settlement in settlements) {
      if (!txns.containsKey(settlement.ledgerTxnId)) {
        final income = settlement.kind == PlanSettlementKind.incomeReceived;
        txns[settlement.ledgerTxnId] = ProjectedTxn(
          id: settlement.ledgerTxnId,
          accountId: settlement.accountId,
          amountCents: settlement.amountCents,
          direction: income ? Direction.inflow : Direction.outflow,
          flow: income ? FlowKind.income : FlowKind.expense,
          status: TxnStatus.ok,
          occurredAt: settlement.occurredOn,
          recordedAt: settlement.occurredOn,
          lifecycle: ProjectionEntityStatus.active,
        ).withLifecycle(
          ProjectionEntityStatus.deleted,
          at: settlement.occurredOn,
        );
      }
      var nodeId = settlement.nodeId;
      while (!projectedPlans.containsKey(nodeId)) {
        final historical = historyById[nodeId];
        projectedPlans[nodeId] = ProjectedPlan(
          id: nodeId,
          parentId: historical?.parentId,
          title: historical?.title ?? nodeId,
          direction: historical?.direction ?? PlanBudgetDirection.outflow,
          amountCents: historical?.amountCents ?? 0,
          periodStart: historical?.period.start ?? settlement.occurredOn,
          periodEnd: historical?.period.end,
          lifecycle: ProjectionEntityStatus.deleted,
        );
        final parentId = historical?.parentId;
        if (parentId == null || projectedPlans.containsKey(parentId)) break;
        nodeId = parentId;
      }
    }

    return LedgerStateProjection._(
      txns,
      projectedPlans,
      {
        for (final settlement in settlements)
          settlement.id: ProjectedPlanSettlement(
            id: settlement.id,
            nodeId: settlement.nodeId,
            txnId: settlement.ledgerTxnId,
            amountCents: settlement.amountCents,
            kind: settlement.kind,
            occurredAt: settlement.occurredOn,
            recordedAt: settlement.occurredOn,
            path: pathOf(settlement),
            status: revokedSettlementIds.contains(settlement.id)
                ? ProjectionEntityStatus.revoked
                : ProjectionEntityStatus.active,
          ),
      },
      ProjectionMetadata(
        appliedOpSeq: appliedOpSeq,
        projectionVersion: projectionVersion,
      ),
    );
  }

  factory LedgerStateProjection.fromParts({
    required Iterable<ProjectedTxn> txns,
    required Iterable<ProjectedPlan> plans,
    required Iterable<ProjectedPlanSettlement> settlements,
    required ProjectionMetadata metadata,
  }) => LedgerStateProjection._(
    {for (final value in txns) value.id: value},
    {for (final value in plans) value.id: value},
    {for (final value in settlements) value.id: value},
    metadata,
  );

  ProjectedTxn? txnById(String id) => _txns[id];
  ProjectedPlan? planById(String id) => _plans[id];
  ProjectedPlanSettlement? settlementById(String id) => _settlements[id];

  Iterable<ProjectedTxn> get txns => _txns.values;
  Iterable<ProjectedPlan> get plans => _plans.values;
  Iterable<ProjectedPlanSettlement> get settlements => _settlements.values;

  Iterable<ProjectedPlanSettlement> effectiveSettlementsOf(String nodeId) =>
      _settlements.values.where(
        (settlement) =>
            settlementTouches(settlement, nodeId) &&
            settlement.isActive &&
            (_txns[settlement.txnId]?.isActive ?? false),
      );

  bool settlementTouches(ProjectedPlanSettlement settlement, String nodeId) =>
      settlement.nodeId == nodeId || settlement.path.contains(nodeId);

  int effectivePaidCentsOf(String nodeId) => effectiveSettlementsOf(nodeId)
      .where((settlement) => settlement.kind == PlanSettlementKind.expensePaid)
      .fold(0, (sum, settlement) => sum + settlement.amountCents);

  int effectiveReceivedCentsOf(String nodeId) =>
      effectiveSettlementsOf(nodeId)
          .where((settlement) => settlement.kind == PlanSettlementKind.incomeReceived)
          .fold(0, (sum, settlement) => sum + settlement.amountCents);

  /// 只处理核心生命周期事件；其它 op 不改变这三类核心状态。
  void apply(Op op) {
    switch (op) {
      case TxnDeleted(:final txnId):
        final txn = _txns[txnId] ?? _placeholderTxn(txnId, op.recordedAt);
        _txns[txnId] = txn.withLifecycle(
          ProjectionEntityStatus.deleted,
          at: op.recordedAt,
        );
      case TxnRestored(:final txnId):
        final txn = _txns[txnId];
        if (txn != null) {
          _txns[txnId] = txn.withLifecycle(ProjectionEntityStatus.active);
        }
      case TxnMergeConfirmed(:final txnIds, :final keepTxnId):
        final survivor = keepTxnId ?? txnIds.firstOrNull;
        if (survivor == null) break;
        _txns.putIfAbsent(
          survivor,
          () => _placeholderTxn(survivor, op.recordedAt),
        );
        for (final txnId in txnIds.where((id) => id != survivor)) {
          final txn = _txns[txnId] ?? _placeholderTxn(txnId, op.recordedAt);
          _txns[txnId] = txn.withLifecycle(
            ProjectionEntityStatus.merged,
            survivorTxnId: survivor,
          );
        }
      case TxnMergeSplit(:final txnIds):
        for (final txnId in txnIds) {
          final txn = _txns[txnId];
          if (txn != null && txn.lifecycle == ProjectionEntityStatus.merged) {
            _txns[txnId] = txn.withLifecycle(ProjectionEntityStatus.active);
          }
        }
      case PlanBudgetNodeCreated(:final node):
        _upsertPlan(node);
      case PlanBudgetNodeRevised(:final node):
        _upsertPlan(node);
      case PlanBudgetNodeClosed(:final nodeId):
        final plan = _plans[nodeId];
        if (plan != null) {
          _plans[nodeId] = plan.copyWith(
            lifecycle: ProjectionEntityStatus.closed,
          );
        }
      case PlanBudgetNodeReopened(:final nodeId):
        final plan = _plans[nodeId];
        if (plan != null) {
          _plans[nodeId] = plan.copyWith(
            lifecycle: ProjectionEntityStatus.active,
          );
        }
      case PlanBudgetNodeMoved(:final nodeId, :final parentId):
        final plan = _plans[nodeId];
        if (plan != null) _plans[nodeId] = plan.copyWith(parentId: parentId);
      case PlanFundingSettlementConfirmed(:final settlement):
        _settlements[settlement.id] = ProjectedPlanSettlement(
          id: settlement.id,
          nodeId: settlement.nodeId,
          txnId: settlement.ledgerTxnId,
          amountCents: settlement.amountCents,
          kind: settlement.kind,
          occurredAt: settlement.occurredOn,
          path: settlement.path,
          recordedAt: op.recordedAt,
          status: ProjectionEntityStatus.active,
        );
      case PlanFundingSettlementRevoked(:final settlementId):
        final settlement = _settlements[settlementId];
        if (settlement != null) {
          _settlements[settlementId] = settlement.revoked(op.recordedAt);
        }
      default:
        break;
    }
    metadata = metadata.copyWith(appliedOpSeq: metadata.appliedOpSeq + 1);
  }

  ProjectedTxn _placeholderTxn(String id, DateTime at) => ProjectedTxn(
    id: id,
    accountId: null,
    amountCents: 0,
    direction: Direction.outflow,
    flow: FlowKind.excluded,
    status: TxnStatus.ok,
    occurredAt: at,
    recordedAt: at,
    lifecycle: ProjectionEntityStatus.active,
  );

  void _upsertPlan(PlanBudgetNode node) {
    final existing = _plans[node.id];
    final projected =
        existing ??
        ProjectedPlan(
          id: node.id,
          parentId: node.parentId,
          title: node.title,
          direction: node.direction,
          amountCents: node.amountCents,
          periodStart: node.period.start,
          periodEnd: node.period.end,
          lifecycle: ProjectionEntityStatus.active,
        );
    _plans[node.id] = projected.withPeriod(
      parentId: node.parentId,
      title: node.title,
      direction: node.direction,
      amountCents: node.amountCents,
      periodStart: node.period.start,
      periodEnd: node.period.end,
    );
  }

  Map<String, Object?> toJson() => {
    'metadata': metadata.toJson(),
    'txns': _txns.values.map((value) => value.toJson()).toList(),
    'plans': _plans.values.map((value) => value.toJson()).toList(),
    'settlements': _settlements.values.map((value) => value.toJson()).toList(),
  };

  factory LedgerStateProjection.fromJson(Map<String, Object?> json) {
    final metadata = ProjectionMetadata.fromJson(
      json['metadata']! as Map<String, Object?>,
    );
    if (metadata.projectionVersion != projectionVersion) {
      throw StateError('不支持的投影版本：${metadata.projectionVersion}');
    }
    return LedgerStateProjection._(
      {
        for (final value in (json['txns']! as List).cast<Map<String, Object?>>())
          value['id']! as String: ProjectedTxn.fromJson(value),
      },
      {
        for (final value
            in (json['plans']! as List).cast<Map<String, Object?>>())
          value['id']! as String: ProjectedPlan.fromJson(value),
      },
      {
        for (final value
            in (json['settlements']! as List).cast<Map<String, Object?>>())
          value['id']! as String: ProjectedPlanSettlement.fromJson(value),
      },
      metadata,
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
