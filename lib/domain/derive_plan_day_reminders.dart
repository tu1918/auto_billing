import 'model/ledger_view.dart';
import 'model/plan.dart';
import 'model/plan_budget.dart';
import 'model/plan_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/smart_repayment_plan.dart';

/// 前一天提醒的口径。
enum PlanDayReminderKind {
  /// 智能还款计划、挂了期次的应付。
  repaymentPlan,

  /// 周期规则生成的支出期次。
  recurringExpense,

  /// 一次性支出计划与支出计划节点的首日。
  spendingPlan,

  /// 没挂分期、但填了到期日的待还欠条。
  datedPayable,
}

final class PlanDayReminder {
  const PlanDayReminder({
    required this.id,
    required this.kind,
    required this.title,
    required this.startsAt,
    this.amountCents = 0,
  });

  final String id;
  final PlanDayReminderKind kind;
  final String title;
  final DateTime startsAt;
  final int amountCents;
}

final class PlanDayBeforeReminders {
  const PlanDayBeforeReminders({
    required this.forDay,
    required this.items,
  });

  final DateTime forDay;
  final List<PlanDayReminder> items;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;

  int countOf(PlanDayReminderKind kind) =>
      items.where((item) => item.kind == kind).length;

  /// 只报类目与数量，不把金额、账户或商户放进通知正文。
  String get summaryText {
    final entries = <String>[];
    void add(String label, PlanDayReminderKind kind) {
      final count = countOf(kind);
      if (count > 0) entries.add('$label $count');
    }

    add('还款计划', PlanDayReminderKind.repaymentPlan);
    add('周期支出', PlanDayReminderKind.recurringExpense);
    add('支出计划', PlanDayReminderKind.spendingPlan);
    add('待还', PlanDayReminderKind.datedPayable);
    return '明天：${entries.join('、')}';
  }
}

/// 生成 [forDay] 当天会开始 / 到期的计划提醒。
///
/// 输入统一走派生视图，避免重复实现业务口径：
/// - 智能还款计划看还款日；
/// - 挂分期计划的应付看期次首日；
/// - 周期支出与有日期的支出看 [PlanningView.flows]；
/// - 支出计划首日看专项目标与未关闭的根计划节点；
/// - 没挂分期但有到期日的待还欠条单独提醒。
PlanDayBeforeReminders derivePlanDayBeforeReminders({
  required PlanningView planning,
  required SmartRepaymentPlanView smartRepaymentPlans,
  required PlanView planView,
  required PlanBudgetView planBudget,
  required Set<String> activePlanNodeIds,
  required List<Borrow> borrows,
  required DateTime now,
  DateTime? forDay,
}) {
  final tomorrow = forDay ?? DateTime(now.year, now.month, now.day + 1);
  final items = <PlanDayReminder>[];

  for (final occurrence in smartRepaymentPlans.occurrences) {
    final dueDate = occurrence.dueDate;
    if (dueDate == null || occurrence.remainingCents <= 0) continue;
    if (!_sameDay(dueDate, tomorrow)) continue;
    items.add(
      PlanDayReminder(
        id: 'smart-repayment:${occurrence.id}',
        kind: PlanDayReminderKind.repaymentPlan,
        title: occurrence.title,
        startsAt: dueDate,
        amountCents: occurrence.remainingCents,
      ),
    );
  }

  final installmentBorrowIds = <String>{};
  for (final flow in planning.flows) {
    if (!_openPlanStates.contains(flow.state)) continue;
    final first = flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
    if (first == null || !_sameDay(first, tomorrow)) continue;
    if (flow.spec.advanceId != null &&
        flow.spec.kind == PlanKind.payable) {
      installmentBorrowIds.add(flow.spec.advanceId!);
    }
    final kind = switch (flow.spec.kind) {
      PlanKind.payable => PlanDayReminderKind.repaymentPlan,
      PlanKind.expense when flow.spec.sourceRuleId != null =>
        PlanDayReminderKind.recurringExpense,
      PlanKind.expense => PlanDayReminderKind.spendingPlan,
      _ => null,
    };
    if (kind == null) continue;
    items.add(
      PlanDayReminder(
        id: 'flow:${flow.spec.id}',
        kind: kind,
        title: flow.spec.title,
        startsAt: first,
        amountCents: flow.remainingCents,
      ),
    );
  }

  for (final summary in planView.summaries) {
    final start = summary.plan.spec.startAt;
    if (start == null ||
        summary.plan.paused ||
        summary.plan.spec.targetDirection != PlanTargetDirection.outflow ||
        !_sameDay(start, tomorrow)) {
      continue;
    }
    items.add(
      PlanDayReminder(
        id: 'plan-start:${summary.plan.id}',
        kind: PlanDayReminderKind.spendingPlan,
        title: summary.plan.spec.title,
        startsAt: start,
        amountCents: summary.plan.spec.targetCents ?? 0,
      ),
    );
  }

  for (final node in planBudget.nodes) {
    if (node.parentId != null ||
        !activePlanNodeIds.contains(node.id) ||
        node.direction != PlanBudgetDirection.outflow ||
        node.amountCents <= 0 ||
        !_sameDay(node.period.start, tomorrow)) {
      continue;
    }
    items.add(
      PlanDayReminder(
        id: 'plan-node-start:${node.id}',
        kind: PlanDayReminderKind.spendingPlan,
        title: node.title,
        startsAt: node.period.start,
        amountCents: node.amountCents,
      ),
    );
  }

  for (final borrow in borrows) {
    if (borrow.cancelled ||
        borrow.isSettled ||
        !borrow.isPayable ||
        installmentBorrowIds.contains(borrow.id) ||
        borrow.dueAt == null ||
        !_sameDay(borrow.dueAt!, tomorrow)) {
      continue;
    }
    items.add(
      PlanDayReminder(
        id: 'borrow-payable:${borrow.id}',
        kind: PlanDayReminderKind.datedPayable,
        title: borrow.reason.isEmpty ? '待还欠条' : borrow.reason,
        startsAt: borrow.dueAt!,
        amountCents: borrow.outstandingCents,
      ),
    );
  }

  final ids = <String>{};
  items.retainWhere((item) => ids.add(item.id));
  items.sort((left, right) {
    final byTime = left.startsAt.compareTo(right.startsAt);
    if (byTime != 0) return byTime;
    final byKind = left.kind.index.compareTo(right.kind.index);
    if (byKind != 0) return byKind;
    return left.title.compareTo(right.title);
  });
  return PlanDayBeforeReminders(forDay: tomorrow, items: List.unmodifiable(items));
}

const _openPlanStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

bool _sameDay(DateTime left, DateTime right) =>
    left.year == right.year && left.month == right.month && left.day == right.day;
