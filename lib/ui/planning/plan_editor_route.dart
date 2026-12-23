// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/rules/report.dart';
import '../pages/expense_plan_editor_page.dart';
import '../pages/plan_editor_page.dart';

/// 攒钱语义：目标型、每月留存、无目标存钱、伴生攒钱，方向虽然是流入，
/// 但归分配页，不算收入规则。
bool isSavingPlanPolicy(PlanSemantics? policy) {
  if (policy == null) return false;
  return policy.savingPlan ||
      policy.usage == PlanUsage.goal ||
      policy.periodicSaveCents != null ||
      policy.goalTargetCents != null ||
      policy.servesBudgetId != null;
}

/// 节点是不是列表里的顶层节点（旧计划迁移时可能出现父节点已不在的孤立节点）。
bool planNodeIsRoot(LedgerSession session, PlanBudgetNode node) {
  final parentId = node.parentId;
  return parentId == null || session.planBudgetView.byId(parentId) == null;
}

/// 顶层支出预算 / 支出目标走支出计划编辑器。
bool _opensExpenseEditor(LedgerSession session, PlanBudgetNode node) {
  if (!planNodeIsRoot(session, node)) return false;
  if (node.direction != PlanBudgetDirection.outflow) return false;
  final usage = session.planSemantics.of(node.id)?.usage;
  return usage == PlanUsage.budget || usage == PlanUsage.goal;
}

/// 顶层攒钱计划走攒钱编辑器。
bool _opensSavingEditor(LedgerSession session, PlanBudgetNode node) {
  if (!planNodeIsRoot(session, node)) return false;
  if (node.direction != PlanBudgetDirection.inflow) return false;
  return isSavingPlanPolicy(session.planSemantics.of(node.id));
}

/// 节点有没有自己的编辑页；没有独立编辑页的节点（子计划 / 明细）只在详情页里
/// 用「修改名称、金额与时间」修订，不露出「编辑」入口。
bool planNodeHasEditor(LedgerSession session, PlanBudgetNode node) =>
    _opensExpenseEditor(session, node) || _opensSavingEditor(session, node);

/// 计划节点的「编辑」入口（「更多操作 → 编辑」）：
/// - 攒钱计划 → [PlanEditorPage]；
/// - 顶层支出预算 / 支出目标 → [ExpensePlanEditorPage]；
/// - 其余节点没有独立编辑页，返回 null。
Widget? planEditorPageForNode({
  required LedgerSession session,
  required PlanBudgetNode node,
  ReportPeriod? initialPeriod,
  VoidCallback? onChanged,
}) {
  if (!planNodeHasEditor(session, node)) return null;
  final period =
      initialPeriod ??
      ReportPeriod.covering(session.now, ReportPeriodUnit.month);
  if (_opensExpenseEditor(session, node)) {
    return ExpensePlanEditorPage(
      session: session,
      initialPeriod: period,
      nodeId: node.id,
      onChanged: onChanged,
    );
  }
  return PlanEditorPage(
    session: session,
    initialPeriod: period,
    planId: node.id,
    onChanged: onChanged,
  );
}
