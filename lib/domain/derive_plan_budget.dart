import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';

PlanBudgetView derivePlanBudgetView(Evidence evidence) => PlanBudgetView(
  nodes: [
    for (final op in evidence.decisions)
      if (op is PlanBudgetNodeCreated) op.node,
  ],
);
