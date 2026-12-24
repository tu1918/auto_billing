import 'plan_budget.dart';
import 'planning.dart';
import 'budget.dart';
import 'plan_semantics.dart';

enum PlanRecurrenceUnit { day, week, month, quarter, year }

/// 每次生成的额度怎样投影到该期日期。
enum PlanRecurrencePlacement {
  /// 在整期内平摊自己负责的额度。
  spread,

  /// 全部安排在每期第一天。
  onStartDay,
}

/// 新生成实例沿用的产品语义。实例创建后拥有独立的语义记录。
final class PlanRecurrenceDefaults {
  const PlanRecurrenceDefaults({
    this.categoryId,
    this.counterpartyId,
    this.preferredAccountId,
    this.rolloverPolicy = BudgetRolloverPolicy.none,
    this.dailyPacingEnabled = true,
    this.dailyPaceCents,
    this.usage = PlanUsage.budget,
    this.timingCertainty = TimingCertainty.fixed,
    this.windowDays = 0,
    this.sourceTxnId,
    this.savingPlan = false,
    this.baselineCents,
  });

  final String? categoryId;
  final String? counterpartyId;
  final String? preferredAccountId;
  final BudgetRolloverPolicy rolloverPolicy;
  final bool dailyPacingEnabled;
  final int? dailyPaceCents;
  final PlanUsage usage;
  final TimingCertainty timingCertainty;
  final int windowDays;
  final String? sourceTxnId;
  final bool savingPlan;

  /// 收入期次的基准金额；物化到节点时写进语义。
  final int? baselineCents;

  Map<String, Object?> toJson() => {
    if (categoryId != null) 'categoryId': categoryId,
    if (counterpartyId != null) 'counterpartyId': counterpartyId,
    if (preferredAccountId != null) 'preferredAccountId': preferredAccountId,
    'rolloverPolicy': rolloverPolicy.name,
    'dailyPacingEnabled': dailyPacingEnabled,
    if (dailyPaceCents != null) 'dailyPaceCents': dailyPaceCents,
    'usage': usage.name,
    'timingCertainty': timingCertainty.name,
    'windowDays': windowDays,
    if (sourceTxnId != null) 'sourceTxnId': sourceTxnId,
    if (savingPlan) 'savingPlan': true,
    if (baselineCents != null) 'baselineCents': baselineCents,
  };

  factory PlanRecurrenceDefaults.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceDefaults(
        categoryId: json['categoryId'] as String?,
        counterpartyId: json['counterpartyId'] as String?,
        preferredAccountId: json['preferredAccountId'] as String?,
        rolloverPolicy:
            BudgetRolloverPolicy.values.asNameMap()[json['rolloverPolicy']] ??
            BudgetRolloverPolicy.none,
        dailyPacingEnabled: json['dailyPacingEnabled'] as bool? ?? true,
        dailyPaceCents: json['dailyPaceCents'] as int?,
        usage: planUsageOf(json['usage'] as String?),
        timingCertainty:
            TimingCertainty.values.asNameMap()[json['timingCertainty']] ??
            TimingCertainty.fixed,
        windowDays: json['windowDays'] as int? ?? 0,
        sourceTxnId: json['sourceTxnId'] as String?,
        savingPlan: json['savingPlan'] as bool? ?? false,
        baselineCents: json['baselineCents'] as int?,
      );
}

/// 一条周期规则的某一版模板。
///
/// 锚点、单位和间隔在创建后固定，修订只改变未来尚未生成实例的标题、金额、
/// 投影和默认语义。已经物化的实例是独立节点，不会随规则修订改变。
final class PlanRecurrenceRule {
  const PlanRecurrenceRule({
    required this.id,
    required this.title,
    required this.direction,
    required this.amountCents,
    required this.ownAmountCents,
    required this.unit,
    required this.interval,
    required this.anchorDate,
    required this.placement,
    required this.effectiveFrom,
    this.endingOn,
    this.maxOccurrences,
    this.budgetId,
    this.defaults = const PlanRecurrenceDefaults(),
  });

  final String id;
  final String title;
  final PlanBudgetDirection direction;
  final int amountCents;
  final int ownAmountCents;
  final PlanRecurrenceUnit unit;
  final int interval;
  final DateTime anchorDate;
  final DateTime? endingOn;
  final int? maxOccurrences;
  final PlanRecurrencePlacement placement;

  /// 归属预算：期次物化时挂到这条预算规则的同期预算节点下面。
  ///
  /// 只对收支类周期规则（`usage = detail`）有意义；预算规则自己是顶层，没有归属。
  final String? budgetId;

  /// 这一版模板从哪一期开始适用；不会切开已经物化的实例。
  final DateTime effectiveFrom;
  final PlanRecurrenceDefaults defaults;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'direction': direction.name,
    'amountCents': amountCents,
    'ownAmountCents': ownAmountCents,
    'unit': unit.name,
    'interval': interval,
    'anchorDate': planBudgetDay(anchorDate).toIso8601String(),
    if (endingOn != null)
      'endingOn': planBudgetDay(endingOn!).toIso8601String(),
    if (maxOccurrences != null) 'maxOccurrences': maxOccurrences,
    if (budgetId != null) 'budgetId': budgetId,
    'placement': placement.name,
    'effectiveFrom': planBudgetDay(effectiveFrom).toIso8601String(),
    'defaults': defaults.toJson(),
  };

  factory PlanRecurrenceRule.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceRule(
        id: json['id']! as String,
        title: json['title']! as String,
        direction: PlanBudgetDirection.values.byName(
          json['direction']! as String,
        ),
        amountCents: json['amountCents']! as int,
        ownAmountCents: json['ownAmountCents']! as int,
        unit: PlanRecurrenceUnit.values.byName(json['unit']! as String),
        interval: json['interval']! as int,
        anchorDate: DateTime.parse(json['anchorDate']! as String),
        endingOn: json['endingOn'] == null
            ? null
            : DateTime.parse(json['endingOn']! as String),
        maxOccurrences: json['maxOccurrences'] as int?,
        budgetId: json['budgetId'] as String?,
        placement: PlanRecurrencePlacement.values.byName(
          json['placement']! as String,
        ),
        effectiveFrom: DateTime.parse(json['effectiveFrom']! as String),
        defaults: PlanRecurrenceDefaults.fromJson(
          json['defaults']! as Map<String, Object?>,
        ),
      );
}

final class CreatePlanRecurrence {
  const CreatePlanRecurrence({
    required this.title,
    required this.direction,
    required this.amountCents,
    this.ownAmountCents,
    required this.unit,
    this.interval = 1,
    required this.anchorDate,
    this.endingOn,
    this.maxOccurrences,
    this.placement = PlanRecurrencePlacement.spread,
    this.budgetId,
    this.defaults = const PlanRecurrenceDefaults(),
  });

  final String title;
  final PlanBudgetDirection direction;
  final int amountCents;
  final int? ownAmountCents;
  final PlanRecurrenceUnit unit;
  final int interval;
  final DateTime anchorDate;
  final DateTime? endingOn;
  final int? maxOccurrences;
  final String? budgetId;
  final PlanRecurrencePlacement placement;
  final PlanRecurrenceDefaults defaults;
}

final class RevisePlanRecurrence {
  const RevisePlanRecurrence({
    required this.ruleId,
    required this.effectiveFrom,
    required this.title,
    required this.amountCents,
    required this.ownAmountCents,
    required this.placement,
    this.endingOn,
    this.budgetId,
    this.maxOccurrences,
    this.defaults = const PlanRecurrenceDefaults(),
  });

  final String ruleId;
  final DateTime effectiveFrom;
  final String title;
  final int amountCents;
  final int ownAmountCents;
  final PlanRecurrencePlacement placement;
  final DateTime? endingOn;
  final int? maxOccurrences;
  final String? budgetId;
  final PlanRecurrenceDefaults defaults;
}

final class StopPlanRecurrence {
  const StopPlanRecurrence({required this.ruleId, required this.effectiveOn});

  final String ruleId;
  final DateTime effectiveOn;
}

final class MaterializePlanRecurrence {
  const MaterializePlanRecurrence({
    required this.ruleId,
    required this.throughDay,
  });

  final String ruleId;
  final DateTime throughDay;
}

final class PlanRecurrenceOccurrence {
  const PlanRecurrenceOccurrence({
    required this.index,
    required this.key,
    required this.nodeId,
    required this.period,
  });

  final int index;
  final String key;
  final String nodeId;
  final PlanBudgetPeriod period;

  Map<String, Object?> toJson() => {
    'index': index,
    'key': key,
    'nodeId': nodeId,
    'period': period.toJson(),
  };

  factory PlanRecurrenceOccurrence.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceOccurrence(
        index: json['index']! as int,
        key: json['key']! as String,
        nodeId: json['nodeId']! as String,
        period: PlanBudgetPeriod.fromJson(
          json['period']! as Map<String, Object?>,
        ),
      );
}

final class PlanRecurrenceView {
  PlanRecurrenceView({
    required Map<String, PlanRecurrenceRule> current,
    required Map<String, List<PlanRecurrenceRule>> versions,
    required Map<String, DateTime> stoppedOn,
    Iterable<String> deletedIds = const [],
    required Map<String, List<PlanRecurrenceOccurrence>> occurrences,
  }) : current = Map.unmodifiable(current),
       versions = Map.unmodifiable(versions),
       stoppedOn = Map.unmodifiable(stoppedOn),
       deletedIds = Set.unmodifiable(deletedIds),
       occurrences = Map.unmodifiable(occurrences);

  /// 最近一版规则，用于展示当前计划模板。
  final Map<String, PlanRecurrenceRule> current;

  final Map<String, List<PlanRecurrenceRule>> versions;
  final Map<String, DateTime> stoppedOn;

  /// 已被删除的规则：从规则管理里隐藏，已物化的期次仍按历史保留。
  final Set<String> deletedIds;
  final Map<String, List<PlanRecurrenceOccurrence>> occurrences;

  /// 未删除的规则（含已停止）。
  Iterable<PlanRecurrenceRule> get visibleRules =>
      current.values.where((rule) => !deletedIds.contains(rule.id));

  /// 未删除且未停止的规则。
  Iterable<PlanRecurrenceRule> get activeRules =>
      visibleRules.where((rule) => !stoppedOn.containsKey(rule.id));

  PlanRecurrenceRule? byId(String id) =>
      deletedIds.contains(id) ? null : current[id];

  PlanRecurrenceRule? versionAt(String ruleId, DateTime occurrenceStart) {
    final day = planBudgetDay(occurrenceStart);
    PlanRecurrenceRule? selected;
    for (final version in versions[ruleId] ?? const <PlanRecurrenceRule>[]) {
      if (!version.effectiveFrom.isAfter(day)) selected = version;
    }
    return selected;
  }

  bool isStoppedOn(String ruleId, DateTime occurrenceStart) {
    final stopped = stoppedOn[ruleId];
    return stopped != null && !stopped.isAfter(planBudgetDay(occurrenceStart));
  }

  List<PlanRecurrenceOccurrence> occurrencesOf(String ruleId) =>
      occurrences[ruleId] ?? const [];
}
