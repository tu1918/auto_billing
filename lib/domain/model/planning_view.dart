import 'planning.dart';

final class PlanningView {
  const PlanningView({required this.rules, required this.flows});

  static const empty = PlanningView(rules: [], flows: []);

  final List<RecurringRule> rules;
  final List<FutureFlow> flows;

  RecurringRule? ruleById(String id) {
    for (final rule in rules) {
      if (rule.id == id) return rule;
    }
    return null;
  }

  List<FutureFlow> flowsBetween(DateTime start, DateTime end) => [
    for (final flow in flows)
      if (_scheduledAt(flow.spec) case final at?)
        if (!at.isBefore(start) && at.isBefore(end)) flow,
  ];
}

DateTime? _scheduledAt(PlannedFlowSpec spec) =>
    spec.expectedAt ?? spec.expectedWindow?.from;
