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
