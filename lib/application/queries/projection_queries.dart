import '../../domain/projection/ledger_projection.dart';

/// 核心投影的统一查询入口。UI 和用例不要直接扫描投影集合。
final class ProjectionQueries {
  const ProjectionQueries(this._projection);

  final LedgerStateProjection _projection;

  ProjectedTxn? txnById(String id) => _projection.txnById(id);

  ProjectedPlan? planById(String id) => _projection.planById(id);

  Iterable<ProjectedPlanSettlement> settlementsOf(String nodeId) =>
      _projection.effectiveSettlementsOf(nodeId);

  int effectivePaidCentsOf(String nodeId) =>
      _projection.effectivePaidCentsOf(nodeId);

  int effectiveReceivedCentsOf(String nodeId) =>
      _projection.effectiveReceivedCentsOf(nodeId);

  bool isTxnActive(String txnId) => _projection.txnById(txnId)?.isActive ?? false;
}
