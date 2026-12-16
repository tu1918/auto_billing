enum LegacyPlanSourceKind { plan, futureFlow, budget, recurringRule }

final class PlanMigrationLink {
  const PlanMigrationLink({
    required this.sourceKind,
    required this.sourceId,
    this.targetId,
    this.pendingReason,
  });

  final LegacyPlanSourceKind sourceKind;
  final String sourceId;
  final String? targetId;
  final String? pendingReason;

  bool get isResolved => targetId != null;

  Map<String, Object?> toJson() => {
    'sourceKind': sourceKind.name,
    'sourceId': sourceId,
    if (targetId != null) 'targetId': targetId,
    if (pendingReason != null) 'pendingReason': pendingReason,
  };

  factory PlanMigrationLink.fromJson(Map<String, Object?> json) =>
      PlanMigrationLink(
        sourceKind: LegacyPlanSourceKind.values.byName(
          json['sourceKind']! as String,
        ),
        sourceId: json['sourceId']! as String,
        targetId: json['targetId'] as String?,
        pendingReason: json['pendingReason'] as String?,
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

  Iterable<PlanMigrationLink> get pending =>
      _links.values.where((link) => !link.isResolved);

  Iterable<PlanMigrationLink> get resolved =>
      _links.values.where((link) => link.isResolved);
}
