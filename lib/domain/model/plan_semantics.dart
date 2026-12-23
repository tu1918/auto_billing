import 'planning.dart';
import 'budget.dart';
import 'plan.dart';

/// 节点的用途。
///
/// [detail] 是明细：本质是一笔待收 / 待支出，可以是周期收支在计划时间范围内的
/// 一个实例，被一笔真实流水结算后结束。
///
/// [subPlan] 是子计划：可以继续往下拆分的计划节点。它自己负责的额度经时间投影
/// 后在期间内产生待收 / 待支出，本身不是「一笔」。
///
/// [due] 是待收待还的伴生计划：由一条真实流水标记而来的一次性外部流入 / 流出，
/// 计划层不挂欠条，状态只看自己的结算记录。
enum PlanUsage { budget, detail, subPlan, goal, due }

/// 解析节点用途。
///
/// 旧值 [PlanUsage.activity] 表达的就是「一笔待收 / 待支出」，按明细读回，
/// 历史数据不需要迁移。
PlanUsage planUsageOf(String? raw) => switch (raw) {
  'budget' => PlanUsage.budget,
  'detail' || 'activity' => PlanUsage.detail,
  'subPlan' => PlanUsage.subPlan,
  'goal' => PlanUsage.goal,
  'due' => PlanUsage.due,
  _ => PlanUsage.budget,
};

/// 计划节点上可以替换的产品语义。
///
/// 这些字段不参与金额守恒，也不复制标题、方向、期间或投影。分类和往来对象
/// 只解释用途；首选账户只是录入建议，不等于资金预留或实际付款账户。
final class PlanSemantics {
  const PlanSemantics({
    required this.nodeId,
    required this.commitment,
    this.categoryId,
    this.counterpartyId,
    this.preferredAccountId,
    this.rolloverPolicy = BudgetRolloverPolicy.none,
    this.dailyPacingEnabled = true,
    this.dailyPaceCents,
    this.usage = PlanUsage.budget,
    this.timingCertainty = TimingCertainty.fixed,
    this.windowDays = 0,
    this.sinkingMode = false,
    this.periodicSaveCents,
    this.fundedByBudgetId,
    this.priority = PlanPriority.normal,
    this.collect = PlanCollect.none,
    this.collectCategoryId,
    this.initialSavedCents = 0,
    this.goalTargetCents,
    this.sourceTxnId,
    this.servesBudgetId,
    this.savingPlan = false,
    this.savingAuto = false,
    this.savingSourceBudgets = const {},
    this.baselineCents,
  });

  final String nodeId;
  final String? categoryId;
  final String? counterpartyId;
  final String? preferredAccountId;
  final CommitmentKind commitment;
  final BudgetRolloverPolicy rolloverPolicy;
  final bool dailyPacingEnabled;
  final int? dailyPaceCents;
  final PlanUsage usage;
  final TimingCertainty timingCertainty;
  final int windowDays;
  final bool sinkingMode;
  final int? periodicSaveCents;
  final String? fundedByBudgetId;
  final PlanPriority priority;
  final PlanCollect collect;
  final String? collectCategoryId;
  final int initialSavedCents;
  final int? goalTargetCents;
  final String? sourceTxnId;

  /// 攒钱计划服务的支出预算节点；只表达用途，不参与金额守恒。
  final String? servesBudgetId;

  /// 无目标的存钱计划；用于把周期存钱从普通收支中区分出来。
  final bool savingPlan;

  /// 每月自动攒：到期月份自动从来源计划的预算占用并计入已攒。
  final bool savingAuto;

  /// 每月攒钱金额的来源：支出计划节点 ID → 每月从该计划预算占用的金额。
  /// 全部来源于同一个计划时只有一条；批量调整时是多条。
  final Map<String, int> savingSourceBudgets;

  /// 收入计划的基准金额：分配规划只按它计算预期收入。
  /// 为空表示沿用计划金额本身；收入目标（`amountCents`）只作期望值展示。
  final int? baselineCents;

  Map<String, Object?> toJson() => {
    'nodeId': nodeId,
    if (categoryId != null) 'categoryId': categoryId,
    if (counterpartyId != null) 'counterpartyId': counterpartyId,
    if (preferredAccountId != null) 'preferredAccountId': preferredAccountId,
    'commitment': commitment.name,
    'rolloverPolicy': rolloverPolicy.name,
    'dailyPacingEnabled': dailyPacingEnabled,
    if (dailyPaceCents != null) 'dailyPaceCents': dailyPaceCents,
    'usage': usage.name,
    'timingCertainty': timingCertainty.name,
    'windowDays': windowDays,
    'sinkingMode': sinkingMode,
    if (periodicSaveCents != null) 'periodicSaveCents': periodicSaveCents,
    if (fundedByBudgetId != null) 'fundedByBudgetId': fundedByBudgetId,
    'priority': priority.name,
    'collect': collect.name,
    if (collectCategoryId != null) 'collectCategoryId': collectCategoryId,
    'initialSavedCents': initialSavedCents,
    if (goalTargetCents != null) 'goalTargetCents': goalTargetCents,
    if (sourceTxnId != null) 'sourceTxnId': sourceTxnId,
    if (servesBudgetId != null) 'servesBudgetId': servesBudgetId,
    if (savingPlan) 'savingPlan': true,
    if (savingAuto) 'savingAuto': true,
    if (savingSourceBudgets.isNotEmpty)
      'savingSourceBudgets': savingSourceBudgets,
    if (baselineCents != null) 'baselineCents': baselineCents,
  };

  factory PlanSemantics.fromJson(Map<String, Object?> json) => PlanSemantics(
    nodeId: json['nodeId']! as String,
    categoryId: json['categoryId'] as String?,
    counterpartyId: json['counterpartyId'] as String?,
    preferredAccountId: json['preferredAccountId'] as String?,
    commitment: CommitmentKind.values.byName(json['commitment']! as String),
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
    sinkingMode: json['sinkingMode'] as bool? ?? false,
    periodicSaveCents: json['periodicSaveCents'] as int?,
    fundedByBudgetId: json['fundedByBudgetId'] as String?,
    priority:
        PlanPriority.values.asNameMap()[json['priority']] ??
        PlanPriority.normal,
    collect:
        PlanCollect.values.asNameMap()[json['collect']] ?? PlanCollect.none,
    collectCategoryId: json['collectCategoryId'] as String?,
    initialSavedCents: json['initialSavedCents'] as int? ?? 0,
    goalTargetCents: json['goalTargetCents'] as int?,
    sourceTxnId: json['sourceTxnId'] as String?,
    servesBudgetId: json['servesBudgetId'] as String?,
    savingPlan: json['savingPlan'] as bool? ?? false,
    savingAuto: json['savingAuto'] as bool? ?? false,
    savingSourceBudgets: _savingSourceBudgets(json['savingSourceBudgets']),
    baselineCents: json['baselineCents'] as int?,
  );
}

final class ConfigurePlanSemantics {
  const ConfigurePlanSemantics({
    required this.nodeId,
    required this.commitment,
    this.categoryId,
    this.counterpartyId,
    this.preferredAccountId,
    this.rolloverPolicy = BudgetRolloverPolicy.none,
    this.dailyPacingEnabled = true,
    this.dailyPaceCents,
    this.usage = PlanUsage.budget,
    this.timingCertainty = TimingCertainty.fixed,
    this.windowDays = 0,
    this.sinkingMode = false,
    this.periodicSaveCents,
    this.fundedByBudgetId,
    this.priority = PlanPriority.normal,
    this.collect = PlanCollect.none,
    this.collectCategoryId,
    this.initialSavedCents = 0,
    this.goalTargetCents,
    this.sourceTxnId,
    this.servesBudgetId,
    this.savingPlan = false,
    this.savingAuto = false,
    this.savingSourceBudgets = const {},
    this.baselineCents,
  });

  final String nodeId;
  final String? categoryId;
  final String? counterpartyId;
  final String? preferredAccountId;
  final CommitmentKind commitment;
  final BudgetRolloverPolicy rolloverPolicy;
  final bool dailyPacingEnabled;
  final int? dailyPaceCents;
  final PlanUsage usage;
  final TimingCertainty timingCertainty;
  final int windowDays;
  final bool sinkingMode;
  final int? periodicSaveCents;
  final String? fundedByBudgetId;
  final PlanPriority priority;
  final PlanCollect collect;
  final String? collectCategoryId;
  final int initialSavedCents;
  final int? goalTargetCents;
  final String? sourceTxnId;
  final String? servesBudgetId;
  final bool savingPlan;
  final bool savingAuto;
  final Map<String, int> savingSourceBudgets;

  /// 收入计划的基准金额；为空表示不设置基准。
  final int? baselineCents;
}

final class PlanSemanticsView {
  PlanSemanticsView(Map<String, PlanSemantics> values)
    : _values = Map.unmodifiable(values);

  final Map<String, PlanSemantics> _values;

  PlanSemantics? of(String nodeId) => _values[nodeId];

  Iterable<PlanSemantics> get all => _values.values;
}

Map<String, int> _savingSourceBudgets(Object? raw) {
  if (raw is! Map) return const {};
  final result = <String, int>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final value = entry.value;
    if (key is! String || value is! int || value <= 0) continue;
    result[key] = value;
  }
  return result;
}
