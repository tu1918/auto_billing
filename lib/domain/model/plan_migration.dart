enum LegacyPlanSourceKind { plan, futureFlow, budget, budgetNode, recurringRule }

final class PlanMigrationLink {
  const PlanMigrationLink({
    required this.sourceKind,
    required this.sourceId,
    this.targetId,
    this.pendingReason,
    this.discarded = false,
  });

  final LegacyPlanSourceKind sourceKind;
  final String sourceId;
  final String? targetId;
  final String? pendingReason;

  /// 手动丢弃：不符合转换条件的旧记录不再被任何视图读取。
  final bool discarded;

  bool get isResolved => targetId != null;

  /// 旧来源已经处理完：要么迁到统一节点，要么被丢弃。
  bool get isSettled => targetId != null || discarded;

  Map<String, Object?> toJson() => {
    'sourceKind': sourceKind.name,
    'sourceId': sourceId,
    if (targetId != null) 'targetId': targetId,
    if (pendingReason != null) 'pendingReason': pendingReason,
    if (discarded) 'discarded': true,
  };

  factory PlanMigrationLink.fromJson(Map<String, Object?> json) =>
      PlanMigrationLink(
        sourceKind: LegacyPlanSourceKind.values.byName(
          json['sourceKind']! as String,
        ),
        sourceId: json['sourceId']! as String,
        targetId: json['targetId'] as String?,
        pendingReason: json['pendingReason'] as String?,
        discarded: json['discarded'] as bool? ?? false,
      );
}

final class PlanMigrationView {
  PlanMigrationView(Iterable<PlanMigrationLink> links)
    : _links = {
        for (final link in links)
          '${link.sourceKind.name}:${link.sourceId}': link,
      };

  final Map<String, PlanMigrationLink> _links;

  PlanMigrationLink? linkOf(LegacyPlanSourceKind kind, String sourceId) =>
      _links['${kind.name}:$sourceId'];

  Iterable<PlanMigrationLink> get links => _links.values;

  Iterable<PlanMigrationLink> get pending =>
      _links.values.where((link) => !link.isSettled);

  Iterable<PlanMigrationLink> get resolved =>
      _links.values.where((link) => link.isResolved);

  Iterable<PlanMigrationLink> get discarded =>
      _links.values.where((link) => link.discarded);
}
