import 'model/plan_budget.dart';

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

    if (node.amountCents <= 0) {
      add(PlanBudgetIssueKind.invalidTotal, '计划总额必须大于 0');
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
