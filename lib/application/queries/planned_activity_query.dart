import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_migration.dart';
import '../session/ledger_session.dart';

final class PlannedActivityItem {
  const PlannedActivityItem({
    required this.nodeId,
    required this.day,
    required this.direction,
    required this.plannedCents,
    this.legacySourceId,
  });

  final String nodeId;
  final DateTime day;
  final PlanBudgetDirection direction;
  final int plannedCents;

  /// 迁移产生的节点保留原记录 ID，方便详情跳转和核对。
  final String? legacySourceId;
}

final class PendingLegacyActivity {
  const PendingLegacyActivity({required this.sourceId, required this.reason});

  final String sourceId;
  final String reason;
}

final class PlannedActivityQueryResult {
  const PlannedActivityQueryResult({
    required this.items,
    required this.pendingLegacy,
  });

  final List<PlannedActivityItem> items;
  final List<PendingLegacyActivity> pendingLegacy;
}

final class PlannedActivityQuery {
  const PlannedActivityQuery({required this.session});

  final LedgerSession session;

  /// 日期范围内由执行节点直接形成的计划，不会把父和子重复相加。
  PlannedActivityQueryResult inRange(DateTime from, DateTime to) {
    final start = _day(from);
    final end = _day(to);
    if (end.isBefore(start)) throw ArgumentError('结束日期不能早于开始日期');
    final sourceByTarget = {
      for (final link in session.planMigration.resolved)
        if (link.targetId != null) link.targetId!: link.sourceId,
    };
    final items = <PlannedActivityItem>[];
    var day = start;
    while (!day.isAfter(end)) {
      final tree = session.planBudgetViewOn(day);
      final daily = session.planBudgetDay(day);
      for (final node in tree.nodes) {
        final amount = daily.ownAmountOf(node.id);
        if (amount == 0) continue;
        items.add(
          PlannedActivityItem(
            nodeId: node.id,
            day: day,
            direction: node.direction,
            plannedCents: amount,
            legacySourceId: sourceByTarget[node.id],
          ),
        );
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }
    final pending = [
      for (final link in session.planMigration.pending)
        if (link.sourceKind == LegacyPlanSourceKind.futureFlow)
          PendingLegacyActivity(
            sourceId: link.sourceId,
            reason: link.pendingReason ?? '旧记录尚未转换',
          ),
    ];
    return PlannedActivityQueryResult(items: items, pendingLegacy: pending);
  }

  DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
}
