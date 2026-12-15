import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_migration.dart';

PlanMigrationView derivePlanMigration(Evidence evidence) {
  final links = <String, PlanMigrationLink>{};
  for (final op in evidence.decisions) {
    if (op is PlanMigrationLinkRecorded) {
      links['${op.link.sourceKind.name}:${op.link.sourceId}'] = op.link;
    }
  }
  return PlanMigrationView(links.values);
}
