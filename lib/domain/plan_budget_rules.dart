import 'model/plan_budget.dart';
import 'model/plan_semantics.dart';

enum PlanBudgetIssueKind {
  invalidCommand,
  invalidTotal,
  ownShareOutsideTotal,
  commitmentsExceedTotal,
  missingParent,
  cycle,
  directionMismatch,
  periodOutsideParent,
  missingRootProjection,
  missingEffectiveProjection,
  invalidProjection,
  accountOnNonLeaf,
  detailHasChildren,
}

final class PlanBudgetIssue {
  const PlanBudgetIssue({
    required this.nodeId,
    required this.kind,
    required this.message,
  });

  final String nodeId;
  final PlanBudgetIssueKind kind;
  final String message;
}

/// 检查当前树是否仍满足计划预算的不变量。
///
/// 写入口也使用同一套规则。诊断本身不修复数据，因此导入过程可以完整列出问题，
/// 页面和迁移程序也能在不修改原记录的情况下决定如何处理。
List<PlanBudgetIssue> diagnosePlanBudget(PlanBudgetView tree) {
  final issues = <PlanBudgetIssue>[];
  for (final node in tree.nodes) {
    void add(PlanBudgetIssueKind kind, String message) {
      issues.add(
        PlanBudgetIssue(nodeId: node.id, kind: kind, message: message),
      );
    }

    // 没有目标的攒钱计划额度就是 0：允许零额度，只拒绝负数。
    if (node.amountCents < 0) {
      add(PlanBudgetIssueKind.invalidTotal, '计划总额不能小于 0');
    }
    final own = tree.ownAmountAt(node.id);
    if (own < 0 || own > node.amountCents) {
      add(PlanBudgetIssueKind.ownShareOutsideTotal, '自己负责的额度超出总额');
    }
    final allocated = tree.allocatedByParent(node.id);
    if (own + allocated > node.amountCents) {
      add(PlanBudgetIssueKind.commitmentsExceedTotal, '自己负责加直接分配超过总额');
    }

    final parent = node.parentId == null ? null : tree.byId(node.parentId!);
    if (node.parentId != null && parent == null) {
      add(PlanBudgetIssueKind.missingParent, '父计划不存在');
    }
    final ancestors = <String>{node.id};
    var ancestor = parent;
    while (ancestor != null) {
      if (!ancestors.add(ancestor.id)) {
        add(PlanBudgetIssueKind.cycle, '父子关系形成循环');
        break;
      }
      ancestor = ancestor.parentId == null
          ? null
          : tree.byId(ancestor.parentId!);
    }
    if (parent != null) {
      if (parent.direction != node.direction) {
        add(PlanBudgetIssueKind.directionMismatch, '子计划与父计划方向不同');
      }
      if (!parent.period.contains(node.period)) {
        add(PlanBudgetIssueKind.periodOutsideParent, '子计划期间超出父计划');
      }
    } else if (node.parentId == null && node.projection == null) {
      add(PlanBudgetIssueKind.missingRootProjection, '根计划没有指定时间投影');
    }

    final explicit = node.projection;
    final effective = explicit ?? _inheritedStraightLine(parent, tree);
    if (explicit == null && own > 0 && effective == null) {
      add(
        PlanBudgetIssueKind.missingEffectiveProjection,
        '可执行的子计划没有明确或可继承的时间投影',
      );
    }
    if (explicit is PlanBudgetByDayProjection &&
        !_validByDay(explicit, own, node.period)) {
      add(
        PlanBudgetIssueKind.invalidProjection,
        '逐日投影必须日期有效、不重复、金额为正且合计等于自己负责额度',
      );
    }
  }
  return issues;
}

PlanBudgetProjection? _inheritedStraightLine(
  PlanBudgetNode? parent,
  PlanBudgetView tree,
) {
  var current = parent;
  while (current != null) {
    final projection = current.projection;
    if (projection != null) {
      return projection is PlanBudgetStraightLineProjection ? projection : null;
    }
    current = current.parentId == null ? null : tree.byId(current.parentId!);
  }
  return null;
}

bool _validByDay(
  PlanBudgetByDayProjection projection,
  int ownAmountCents,
  PlanBudgetPeriod period,
) {
  final days = <DateTime>{};
  var total = 0;
  for (final entry in projection.entries) {
    final day = planBudgetDay(entry.day);
    if (!days.add(day) || !period.containsDay(day) || entry.amountCents <= 0) {
      return false;
    }
    total += entry.amountCents;
  }
  return total == ownAmountCents;
}

/// 检查语义是否仍满足计划与账户的边界：账户关联只允许出现在叶子上。
///
/// 写入口拦得住「当前不是叶子却带账户」，拦不住「先带账户、后长出子节点」，
/// 所以这条规则由诊断兜底暴露。账户关联是可选的预计落点，不构成约束。
List<PlanBudgetIssue> diagnosePlanSemantics({
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
}) {
  final issues = <PlanBudgetIssue>[];
  for (final node in tree.nodes) {
    final policy = semantics.of(node.id);
    if (policy?.usage != PlanUsage.detail) continue;
    if (tree.childrenOf(node.id).isEmpty) continue;
    issues.add(
      PlanBudgetIssue(
        nodeId: node.id,
        kind: PlanBudgetIssueKind.detailHasChildren,
        message: '明细是一笔待收待支出，不能有子项',
      ),
    );
  }
  for (final policy in semantics.all) {
    final accountId = policy.preferredAccountId;
    if (accountId == null || accountId.isEmpty) continue;
    final node = tree.byId(policy.nodeId);
    if (node == null) continue;
    if (tree.childrenOf(node.id).isEmpty) continue;
    issues.add(
      PlanBudgetIssue(
        nodeId: node.id,
        kind: PlanBudgetIssueKind.accountOnNonLeaf,
        message: '只有叶子计划可以关联预计落点账户',
      ),
    );
  }
  return issues;
}
