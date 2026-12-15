import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_semantics.dart';

PlanSemanticsView derivePlanSemantics(Evidence evidence) {
  final values = <String, PlanSemantics>{};
  for (final op in evidence.decisions) {
    if (op is PlanSemanticsChanged) {
      values[op.semantics.nodeId] = op.semantics;
    }
  }
  return PlanSemanticsView(values);
}
