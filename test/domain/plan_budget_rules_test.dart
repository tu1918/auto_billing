import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/plan_budget_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PlanBudgetPeriod day(int value) => PlanBudgetPeriod(
    start: DateTime(2026, 12, value),
    end: DateTime(2026, 12, value),
  );

  test('诊断报告额度、期间和投影问题，不修改或修复原树', () {
    final parent = PlanBudgetNode(
      id: 'parent',
      title: '父计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 1000,
      ownAmountCents: 800,
      period: day(15),
      projection: const PlanBudgetStraightLineProjection(),
    );
    final child = PlanBudgetNode(
      id: 'child',
      parentId: 'parent',
      title: '子计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 500,
      ownAmountCents: 500,
      period: day(16),
      projection: PlanBudgetByDayProjection(
        entries: [
          PlanBudgetAmountOnDay(day: DateTime(2026, 12, 16), amountCents: 400),
        ],
      ),
    );
    final tree = PlanBudgetView(nodes: [parent, child]);

    final issues = diagnosePlanBudget(tree);
    expect(
      issues.map((issue) => issue.kind),
      containsAll([
        PlanBudgetIssueKind.commitmentsExceedTotal,
        PlanBudgetIssueKind.periodOutsideParent,
        PlanBudgetIssueKind.invalidProjection,
      ]),
    );
    expect(identical(tree.byId('child'), child), isTrue);
  });

  test('诊断报告非叶子节点上的账户关联，关联本身是可选的', () {
    final parent = PlanBudgetNode(
      id: 'parent',
      title: '父计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 1000,
      ownAmountCents: 500,
      period: day(15),
      projection: const PlanBudgetStraightLineProjection(),
    );
    final child = PlanBudgetNode(
      id: 'child',
      parentId: 'parent',
      title: '子计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 500,
      ownAmountCents: 500,
      period: day(15),
    );
    final tree = PlanBudgetView(nodes: [parent, child]);
    final semantics = PlanSemanticsView({
      'parent': const PlanSemantics(
        nodeId: 'parent',
        commitment: CommitmentKind.discretionary,
        preferredAccountId: 'acct:零钱',
      ),
      'child': const PlanSemantics(
        nodeId: 'child',
        commitment: CommitmentKind.discretionary,
        preferredAccountId: 'acct:银行卡',
      ),
    });

    final issues = diagnosePlanSemantics(tree: tree, semantics: semantics);
    expect(issues.map((issue) => issue.nodeId), ['parent']);
    expect(issues.single.kind, PlanBudgetIssueKind.accountOnNonLeaf);
    expect(
      diagnosePlanSemantics(
        tree: tree,
        semantics: PlanSemanticsView(const {}),
      ),
      isEmpty,
    );
  });

  test('缺少父项和不存在的投影分别成为可处理的问题', () {
    final orphan = PlanBudgetNode(
      id: 'orphan',
      parentId: 'missing',
      title: '孤立子项',
      direction: PlanBudgetDirection.inflow,
      amountCents: 500,
      period: day(15),
    );
    final issues = diagnosePlanBudget(PlanBudgetView(nodes: [orphan]));
    expect(
      issues.map((issue) => issue.kind),
      containsAll([
        PlanBudgetIssueKind.missingParent,
        PlanBudgetIssueKind.missingEffectiveProjection,
      ]),
    );
  });
}
