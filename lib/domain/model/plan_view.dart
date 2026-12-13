import 'budget_view.dart';
import 'plan.dart';

// lib/domain/model/plan_view.dart
/// 按证据全量累计的已结算金额，不受派生窗口限制。
final class PlanSettledTotals {
  const PlanSettledTotals({
    this.inCents = 0,
    this.outCents = 0,
    this.expenseCents = 0,
    this.incomeCents = 0,
    this.transferCents = 0,
    this.repaymentCents = 0,
  });

  final int inCents;
  final int outCents;
  final int expenseCents;
  final int incomeCents;
  final int transferCents;
  final int repaymentCents;
}

/// 进行中专项目标的资金来源推导。纯计划层数学，不需要账户。
final class PlanFunding {
  const PlanFunding({
    required this.planId,
    required this.needCents,
    required this.savedCents,
    required this.expectedExternalCents,
    required this.externalCents,
    required this.dailyNeedCents,
    required this.monthlyContributionCents,
    required this.savingStart,
    this.deadline,
    this.expectedDate,
  });

  final String planId;

  /// 所需总额：攒钱型是目标，支出型是上限或成员流出合计。
  final int needCents;

  /// 已有逻辑留存；支出型已经扣掉被成员花掉的部分，不为负。
  final int savedCents;

  /// 蓄水截止日前归属本规划的未结预期专款流入。
  final int expectedExternalCents;

  /// 外部合计，不超过所需总额。
  final int externalCents;

  /// 外部覆盖不了、默认由日常预算承担的缺口。
  final int dailyNeedCents;

  /// 每月让出额：有截止日按剩余月数反推，无截止日取每月计划留存。
  final int monthlyContributionCents;

  /// 开始从日常预算按月留存的日期：攒钱型若首日在未来则取首日，其余取今天。
  final DateTime savingStart;

  final DateTime? deadline;

  /// 只在没有截止日、填了每月计划留存时给出。
  final DateTime? expectedDate;
}

/// 规划自己的收支相抵曲线：只按成员的保守落点累计「流入 − 流出」，
/// 与现金池可行性完全独立，永不合计。
final class PlanNetCurve {
  const PlanNetCurve({
    required this.minCents,
    required this.minAt,
    required this.endingCents,
  });

  final int minCents;
  final DateTime minAt;
  final int endingCents;
}

final class PlanSummary {
  const PlanSummary({
    required this.plan,
    required this.phase,
    required this.settled,
    required this.openInCents,
    required this.openOutCents,
    required this.openExpenseCents,
    required this.openIncomeCents,
    required this.openTransferCents,
    required this.openRepaymentCents,
    required this.collectedExpenseCents,
    required this.openDirectFlowIds,
    required this.openRuleIds,
    required this.hidden,
    this.effectiveStartAt,
    this.effectiveEndAt,
    this.netCurve,
    this.funding,
  });

  final Plan plan;
  final PlanPhase phase;
  final DateTime? effectiveStartAt;
  final DateTime? effectiveEndAt;
  final PlanSettledTotals settled;
  final int openInCents;
  final int openOutCents;
  final int openExpenseCents;
  final int openIncomeCents;
  final int openTransferCents;
  final int openRepaymentCents;
  final PlanNetCurve? netCurve;
  final PlanFunding? funding;

  /// 按规划期（可选类目）派生归集的未关联实际支出；只展示，不写 op。
  final int collectedExpenseCents;
  final List<String> openDirectFlowIds;
  final List<String> openRuleIds;

  /// 已结束、从未被成员引用且无留存记录的规划：不再展示，相当于删除。
  final bool hidden;

  int get totalOutCents => settled.outCents + openOutCents;
  int get totalInCents => settled.inCents + openInCents;

  /// 一期的规划「实际支出」唯一入口：已结算流出 + 派生归集（两者已去重）。
  int get actualSpentCents => settled.outCents + collectedExpenseCents;
  int get openMemberCount => openDirectFlowIds.length + openRuleIds.length;
}

/// 联合规划视图项：形式平级，底层统一。
sealed class UnifiedPlanItem {
  const UnifiedPlanItem();
}

final class RoutineBudgetPlanItem extends UnifiedPlanItem {
  const RoutineBudgetPlanItem(this.envelope);

  final BudgetEnvelope envelope;
}

final class SpecialPlanItem extends UnifiedPlanItem {
  const SpecialPlanItem(this.summary);

  final PlanSummary summary;
}

final class PlanView {
  const PlanView({required this.summaries, required this.allSummaries});

  static const empty = PlanView(summaries: [], allSummaries: []);

  /// 展示给用户的专项目标列表（不含已删除的空规划）。
  final List<PlanSummary> summaries;

  /// 含隐藏规划的全量索引。
  final List<PlanSummary> allSummaries;

  PlanSummary? summaryById(String id) {
    for (final summary in allSummaries) {
      if (summary.plan.id == id) return summary;
    }
    return null;
  }
}
