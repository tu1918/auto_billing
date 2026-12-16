import 'ledger_view.dart';
import 'plan.dart';
import 'plan_view.dart';
import 'planning.dart';

/// 挂了期次的欠条的归还计划摘要：未结清的期次数、下一期首日、
/// 未结清期次的金额合计和其中冲本金的部分。
/// 欠条的未结金额和它下面的归还期次是同一笔钱的两种看法，不相加；
/// 两者对不上时只提示，不自动改排期。
final class BorrowPlanSummary {
  const BorrowPlanSummary({
    required this.openCount,
    required this.nextFirstDay,
    required this.remainingCents,
    required this.principalCents,
    required this.borrowOutstandingCents,
  });

  final int openCount;
  final DateTime? nextFirstDay;
  final int remainingCents;
  final int principalCents;
  final int borrowOutstandingCents;

  /// 计划合计与欠条未结金额对不上（比如多还了一笔，或利息估少了）。
  bool get inconsistent =>
      openCount > 0 && remainingCents != borrowOutstandingCents;
}

final class PlanningView {
  const PlanningView({
    required this.rules,
    required this.flows,
    this.plans = const [],
    this.savedByPlan = const {},
    this.settledByPlan = const {},
    this.fundings = const [],
    this.settledTxnIds = const {},
    this.referencedPlans = const {},
    this.pausedPlans = const {},
    this.deletedPlans = const {},
  });

  static const empty = PlanningView(rules: [], flows: []);

  final List<RecurringRule> rules;
  final List<FutureFlow> flows;

  /// 派生出的专项目标，按 id 排序。
  final List<Plan> plans;

  /// 逻辑留存的净累计，可能为负（调出多于拨入时由用例层拒绝）。
  final Map<String, int> savedByPlan;

  /// 按证据全量累计的已结算金额，不受派生窗口限制。
  final Map<String, PlanSettledTotals> settledByPlan;

  /// 进行中且提前留存的专项目标的资金来源推导。
  final List<PlanFunding> fundings;

  /// 已经关联到期次的真实流水 id，派生归集时用来去重。
  final Set<String> settledTxnIds;

  /// 被成员引用过的规划。
  final Set<String> referencedPlans;

  /// 已暂停的规划：还在，但不再要求留存。
  final Set<String> pausedPlans;

  /// 已删除的规划：不再出现在任何列表里。
  final Set<String> deletedPlans;

  Plan? planById(String id) {
    for (final plan in plans) {
      if (plan.id == id) return plan;
    }
    return null;
  }

  PlanFunding? fundingOf(String planId) {
    for (final funding in fundings) {
      if (funding.planId == planId) return funding;
    }
    return null;
  }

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

  /// 某条欠条的归还计划摘要；没有挂期次且欠条不存在时为空。
  BorrowPlanSummary? borrowPlanSummary(
    String advanceId, {
    required List<Borrow> borrows,
  }) {
    final open =
        flows
            .where(
              (flow) =>
                  flow.spec.advanceId == advanceId &&
                  _openPlanStates.contains(flow.state),
            )
            .toList()
          ..sort((a, b) {
            final at = _scheduledAt(a.spec);
            final bt = _scheduledAt(b.spec);
            if (at == null && bt == null) return a.spec.id.compareTo(b.spec.id);
            if (at == null) return 1;
            if (bt == null) return -1;
            return at.compareTo(bt);
          });
    final borrow = borrows.where((item) => item.id == advanceId).firstOrNull;
    if (open.isEmpty && borrow == null) return null;
    var remaining = 0;
    var principal = 0;
    for (final flow in open) {
      remaining += flow.remainingCents;
      principal += flow.spec.principalOf(flow.remainingCents);
    }
    return BorrowPlanSummary(
      openCount: open.length,
      nextFirstDay: open.isEmpty ? null : _scheduledAt(open.first.spec),
      remainingCents: remaining,
      principalCents: principal,
      borrowOutstandingCents: borrow?.outstandingCents ?? 0,
    );
  }

  /// 未排期的未结对外往来：没挂归还期次、也没填到期日，
  /// 进不了任何时间窗，但仍然是悬着的债。在规划里单独列出，
  /// 显示为「没有具体的结清时间」。已结清、已取消、内部往来除外。
  List<Borrow> unscheduledBorrows(List<Borrow> borrows) => [
    for (final borrow in borrows)
      if (!borrow.isSettled &&
          !borrow.cancelled &&
          borrow.dueAt == null &&
          (borrow.isExternalReceivable || borrow.isPayable) &&
          !flows.any(
            (flow) =>
                flow.spec.advanceId == borrow.id &&
                _openPlanStates.contains(flow.state),
          ))
        borrow,
  ];
}

const _openPlanStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

DateTime? _scheduledAt(PlannedFlowSpec spec) =>
    spec.expectedAt ?? spec.expectedWindow?.from;
