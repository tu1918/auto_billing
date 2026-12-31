import '../application/session/ledger_session.dart';
import '../core/money.dart';
import '../domain/model/budget.dart';
import '../domain/model/budget_view.dart';
import '../domain/model/planning.dart';
import 'adapters/budget_entry_plan_adapter.dart';

/// 首页预算进度可以固定看的一条预算。
///
/// [ref] 是稳定引用：预算规则生成的期次用规则 id（跨期仍然匹配），
/// 其它预算节点用节点 id。
final class HomeBudgetProgressOption {
  const HomeBudgetProgressOption({
    required this.ref,
    required this.title,
    required this.subtitle,
  });

  final String ref;
  final String title;
  final String subtitle;
}

/// 一条预算在首页预算进度里的稳定引用。
String homeBudgetProgressRefOf(LedgerSession session, String nodeId) {
  final ruleId = budgetRuleIdOfNode(session, nodeId);
  return ruleId == null ? 'node:$nodeId' : 'rule:$ruleId';
}

/// 首页预算进度可选的支出预算，按当前预算视图的顺序。
List<HomeBudgetProgressOption> homeBudgetProgressOptions(
  LedgerSession session,
) {
  final result = <HomeBudgetProgressOption>[];
  final seen = <String>{};
  for (final envelope in session.budgetNow.envelopes) {
    if (envelope.direction != PlanDirection.outflow) continue;
    final ref = homeBudgetProgressRefOf(session, envelope.planId);
    if (!seen.add(ref)) continue;
    result.add(
      HomeBudgetProgressOption(
        ref: ref,
        title: _homeBudgetTitle(session, envelope),
        subtitle:
            '¥ ${Money(envelope.actualCents)} / ¥ ${Money(envelope.spendableCents)}'
            ' · ${envelope.periodStart.month}.${envelope.periodStart.day}'
            '–${envelope.periodEnd.subtract(const Duration(days: 1)).month}.'
            '${envelope.periodEnd.subtract(const Duration(days: 1)).day}',
      ),
    );
  }
  return result;
}

/// 按引用找到当前预算视图里的那条预算；找不到返回空（回到默认选择）。
BudgetEnvelope? homeBudgetProgressEnvelope(
  LedgerSession session,
  BudgetView budget,
  String? ref,
) {
  if (ref == null || ref.isEmpty) return null;
  for (final envelope in budget.envelopes) {
    if (envelope.direction != PlanDirection.outflow) continue;
    if (homeBudgetProgressRefOf(session, envelope.planId) == ref) {
      return envelope;
    }
  }
  return null;
}

/// 首页预算进度条上显示的预算名。
String homeBudgetProgressTitle(
  LedgerSession session,
  BudgetEnvelope envelope,
) => _homeBudgetTitle(session, envelope);

String _homeBudgetTitle(LedgerSession session, BudgetEnvelope envelope) {
  final node = session.planBudgetView.byId(envelope.planId);
  final title = node?.title.trim();
  if (title != null && title.isNotEmpty) return title;
  if (envelope.scope == BudgetScope.category) {
    final category = envelope.categoryId == null
        ? null
        : session.view.categories.pathOf(envelope.categoryId!);
    if (category != null && category.isNotEmpty) return category;
  }
  return envelope.direction == PlanDirection.inflow ? '收入预算' : '支出预算';
}
