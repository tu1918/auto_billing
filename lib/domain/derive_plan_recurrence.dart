import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_recurrence.dart';

PlanRecurrenceView derivePlanRecurrenceView(Evidence evidence) {
  final current = <String, PlanRecurrenceRule>{};
  final versions = <String, List<PlanRecurrenceRule>>{};
  final stoppedOn = <String, DateTime>{};
  final deleted = <String>{};
  final occurrences = <String, List<PlanRecurrenceOccurrence>>{};

  for (final op in evidence.decisions) {
    switch (op) {
      case PlanRecurrenceRuleCreated(:final rule):
        current[rule.id] = rule;
        versions[rule.id] = [rule];
      case PlanRecurrenceRuleRevised(:final rule):
        current[rule.id] = rule;
        versions[rule.id] = [
          ...versions[rule.id] ?? const <PlanRecurrenceRule>[],
          rule,
        ];
      case PlanRecurrenceRuleStopped(:final ruleId, :final effectiveOn):
        stoppedOn[ruleId] = effectiveOn;
      case PlanRecurrenceRuleDeleted(:final ruleId):
        deleted.add(ruleId);
      case PlanRecurrenceMaterialized(
        :final ruleId,
        occurrences: final created,
      ):
        occurrences[ruleId] = [
          ...occurrences[ruleId] ?? const <PlanRecurrenceOccurrence>[],
          ...created,
        ];
      default:
        break;
    }
  }
  return PlanRecurrenceView(
    current: current,
    versions: versions,
    stoppedOn: stoppedOn,
    deletedIds: deleted,
    occurrences: occurrences,
  );
}
