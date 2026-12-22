import 'repayment_method.dart';

enum SmartRepaymentDirection { payable, receivable }

/// 出账日当天的交易属于哪一期。
///
/// 不同银行的处理不一致，所以这里只描述内置的两种常见规则。发行方还可以
/// 实现 [StatementCutoffHandler]，把自己的规则注册进
/// [StatementCutoffRegistry]；账户账期不依赖写死的日期比较。
enum StatementDayTreatment { currentCycle, nextCycle }

abstract interface class StatementCutoffHandler {
  String get id;

  /// 返回这笔交易归属周期的截止出账日。
  DateTime statementDateFor(DateTime occurredOn, int statementDay);
}

final class MonthlyStatementCutoffHandler implements StatementCutoffHandler {
  const MonthlyStatementCutoffHandler({
    required this.id,
    required this.statementDayTreatment,
  });

  @override
  final String id;

  final StatementDayTreatment statementDayTreatment;

  @override
  DateTime statementDateFor(DateTime occurredOn, int statementDay) {
    final day = _calendarDay(occurredOn);
    var statement = _dayInMonth(day.year, day.month, statementDay);
    final onStatementDay = day == statement;
    if (day.isAfter(statement) ||
        (onStatementDay &&
            statementDayTreatment == StatementDayTreatment.nextCycle)) {
      statement = _dayInMonth(day.year, day.month + 1, statementDay);
    }
    return statement;
  }
}

/// 可注册的账期处理规则表。调用方可以注入自己的发行机构规则，不需要修改
/// 账期算法或持久化格式。
final class StatementCutoffRegistry {
  const StatementCutoffRegistry({
    this.handlers = standardStatementCutoffHandlers,
  });

  final List<StatementCutoffHandler> handlers;

  StatementCutoffHandler require(String id) {
    for (final handler in handlers) {
      if (handler.id == id) return handler;
    }
    throw ArgumentError('未知的账期处理规则：$id');
  }

  bool contains(String id) => handlers.any((handler) => handler.id == id);
}

const String defaultStatementCutoffRuleId = 'monthly:statement-day-next';
const String currentCycleStatementCutoffRuleId =
    'monthly:statement-day-current';

const standardStatementCutoffHandlers = <StatementCutoffHandler>[
  MonthlyStatementCutoffHandler(
    id: defaultStatementCutoffRuleId,
    statementDayTreatment: StatementDayTreatment.nextCycle,
  ),
  MonthlyStatementCutoffHandler(
    id: currentCycleStatementCutoffRuleId,
    statementDayTreatment: StatementDayTreatment.currentCycle,
  ),
];

const String huabeiRepaymentPlanId = 'repayment:huabei';
const String douyinRepaymentPlanId = 'repayment:douyin-monthly';
const String jdRepaymentPlanId = 'repayment:jd-baitiao';
const String creditCardRepaymentPlanId = 'repayment:credit-card';

/// 内置智能还款计划的稳定身份。它们只是一笔负债账户在规划页的展示与操作
/// 入口，并不是与账户并列的另一套实体。
const String huabeiPlanAccountId = 'acct:花呗';
const String douyinPlanAccountId = 'acct:抖音月付';
const String jdPlanAccountId = 'acct:京东白条';
const String creditCardPlanAccountId = 'acct:信用卡';

final class SmartRepaymentPlanProfile {
  const SmartRepaymentPlanProfile({
    required this.id,
    required this.accountId,
    required this.title,
    required this.providerId,
    required this.direction,
    required this.handlerId,
    this.statementDay,
    this.dueDay,
    this.archived = false,
    this.builtIn = false,
  });

  final String id;

  /// 统一账户模型中的负债账户。产品界面不暴露这个字段。
  final String accountId;
  final String title;
  final String providerId;
  final SmartRepaymentDirection direction;
  final String handlerId;
  final int? statementDay;
  final int? dueDay;
  final bool archived;
  final bool builtIn;

  SmartRepaymentPlanProfile copyWith({
    String? title,
    String? providerId,
    String? handlerId,
    Object? statementDay = _unchanged,
    Object? dueDay = _unchanged,
    bool? archived,
  }) => SmartRepaymentPlanProfile(
    id: id,
    accountId: accountId,
    title: title ?? this.title,
    providerId: providerId ?? this.providerId,
    direction: direction,
    handlerId: handlerId ?? this.handlerId,
    statementDay: identical(statementDay, _unchanged)
        ? this.statementDay
        : statementDay as int?,
    dueDay: identical(dueDay, _unchanged) ? this.dueDay : dueDay as int?,
    archived: archived ?? this.archived,
    builtIn: builtIn,
  );
}

const Object _unchanged = Object();

const builtInSmartRepaymentPlanProfiles = <SmartRepaymentPlanProfile>[
  SmartRepaymentPlanProfile(
    id: huabeiRepaymentPlanId,
    accountId: huabeiPlanAccountId,
    title: '花呗',
    providerId: 'ant:huabei',
    direction: SmartRepaymentDirection.payable,
    handlerId: defaultStatementCutoffRuleId,
    builtIn: true,
  ),
  SmartRepaymentPlanProfile(
    id: douyinRepaymentPlanId,
    accountId: douyinPlanAccountId,
    title: '抖音月付',
    providerId: 'douyin:monthly-pay',
    direction: SmartRepaymentDirection.payable,
    handlerId: defaultStatementCutoffRuleId,
    builtIn: true,
  ),
  SmartRepaymentPlanProfile(
    id: jdRepaymentPlanId,
    accountId: jdPlanAccountId,
    title: '京东白条',
    providerId: 'jd:baitiao',
    direction: SmartRepaymentDirection.payable,
    handlerId: defaultStatementCutoffRuleId,
    builtIn: true,
  ),
  SmartRepaymentPlanProfile(
    id: creditCardRepaymentPlanId,
    accountId: creditCardPlanAccountId,
    title: '信用卡',
    providerId: 'bank:credit-card',
    direction: SmartRepaymentDirection.payable,
    handlerId: defaultStatementCutoffRuleId,
    builtIn: true,
  ),
];

SmartRepaymentPlanProfile? builtInSmartRepaymentPlanProfileById(String id) {
  for (final profile in builtInSmartRepaymentPlanProfiles) {
    if (profile.id == id) return profile;
  }
  return null;
}

/// 这个信贷产品开放的还款方式。
///
/// 金额等于实际欠款时直接全额核销，不经过这里；金额小于欠款时只列出产品
/// 真正支持的还款方式。内置的花呗 / 抖音月付 / 京东白条 / 信用卡期次按账期
/// 自动归集，目前只开放直接部分还款；后续产品支持账单分期时在这里放开
/// [RepaymentMethod.installment]。
List<RepaymentMethod> creditProductRepaymentMethods(
  SmartRepaymentPlanProfile profile,
) => const [RepaymentMethod.partial];

final class SmartRepaymentPlanView {
  const SmartRepaymentPlanView({
    this.profiles = const [],
    this.occurrences = const [],
  });

  static const empty = SmartRepaymentPlanView();

  final List<SmartRepaymentPlanProfile> profiles;
  final List<SmartRepaymentOccurrence> occurrences;

  SmartRepaymentPlanProfile? profileById(String id) {
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  Iterable<SmartRepaymentOccurrence> occurrencesOf(String profileId) =>
      occurrences.where((item) => item.profileId == profileId);
}

enum SmartRepaymentOccurrenceState { accumulating, frozen, overdue, settled }

/// 一期计划里的一笔还款记录。
///
/// [transferId] 指向记账时写的资金转移 op：对负债账户是流入（冲减欠款），
/// 对资金池是流出。详情页用它把两侧流水对上。
final class SmartRepaymentPayment {
  const SmartRepaymentPayment({
    required this.opId,
    required this.amountCents,
    required this.occurredOn,
    this.transferId,
  });

  final String opId;
  final int amountCents;
  final DateTime occurredOn;
  final String? transferId;
}

/// 一个负债账户按账期归集出的智能还款计划。普通消费通常形成当期与下期
/// 两条；这不是全局上限，分期和未结历史账期都可以产生更多计划。
final class SmartRepaymentOccurrence {
  const SmartRepaymentOccurrence({
    required this.id,
    required this.profileId,
    required this.accountId,
    required this.title,
    required this.direction,
    required this.statementDate,
    required this.dueDate,
    required this.totalCents,
    required this.paidCents,
    required this.chargeTxnIds,
    required this.state,
    this.payments = const [],
    this.impactStart,
    this.settledAt,
  });

  final String id;
  final String profileId;
  final String accountId;
  final String title;
  final SmartRepaymentDirection direction;

  /// 没有配置出账日时为空：此时只形成一个未定账期的计划。
  final DateTime? statementDate;

  /// 没有配置还款日时为空：计划仍会出现在计划列表，但不会落到收支日历。
  final DateTime? dueDate;
  final int totalCents;
  final int paidCents;
  final List<String> chargeTxnIds;
  final SmartRepaymentOccurrenceState state;

  /// 这期的还款记录，按发生时间升序。
  final List<SmartRepaymentPayment> payments;

  /// 影响范围起点：这期最早一笔消费的发生日。为空表示没有消费来源。
  final DateTime? impactStart;

  /// 实际结清时间：累计还款达到应还总额的那一天。
  final DateTime? settledAt;

  int get remainingCents => totalCents - paidCents;
  bool get hasKnownDate => dueDate != null;
  bool get frozen => state != SmartRepaymentOccurrenceState.accumulating;
  bool get isSettled => state == SmartRepaymentOccurrenceState.settled;

  /// 预计结清时间：已结清取实际结清日，未结清取还款日。
  /// 没有还款日时为空，表示影响范围一直延续到现在（长期负债）。
  DateTime? get expectedSettleDate => settledAt ?? dueDate;
}

DateTime _calendarDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

DateTime _dayInMonth(int year, int month, int day) {
  final lastDay = DateTime(year, month + 1, 0).day;
  final clamped = day < 1 ? 1 : (day > lastDay ? lastDay : day);
  return DateTime(year, month, clamped);
}
