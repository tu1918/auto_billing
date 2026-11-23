import 'budget.dart';
import 'planning.dart';

final class BudgetEnvelope {
  const BudgetEnvelope({
    required this.planId,
    required this.period,
    required this.periodStart,
    required this.periodEnd,
    required this.direction,
    required this.scope,
    required this.allocatedCents,
    required this.actualCents,
    required this.committedCents,
    required this.forecastCents,
    required this.rolloverPolicy,
    this.categoryId,
  });

  final String planId;
  final BudgetPeriodUnit period;
  final DateTime periodStart;
  final DateTime periodEnd;
  final PlanDirection direction;
  final BudgetScope scope;
  final String? categoryId;
  final int allocatedCents;
  final int actualCents;
  final int committedCents;
  final int forecastCents;
  final BudgetRolloverPolicy rolloverPolicy;

  int get availableCents => allocatedCents - actualCents;

  int get freeAfterCommittedCents =>
      allocatedCents - actualCents - committedCents;

  double get progress {
    if (allocatedCents == 0) return actualCents == 0 ? 0 : 1;
    return actualCents / allocatedCents;
  }
}

final class BudgetView {
  const BudgetView({required this.at, required this.envelopes});

  static const empty = BudgetView(at: null, envelopes: []);

  final DateTime? at;
  final List<BudgetEnvelope> envelopes;
}
