import '../domain/projection/ledger_projection.dart';

/// 状态投影的持久化端口。投影坏掉可以随时从事件日志重建，因此这不是
/// 第二份权威数据；恢复备份后通常应直接重建投影。
abstract interface class ProjectionStore {
  Future<LedgerStateProjection?> load();

  /// 保存整份投影快照。实现必须原子替换，不允许读到半批状态。
  Future<void> save(LedgerStateProjection projection);

  Future<void> clear();
}
