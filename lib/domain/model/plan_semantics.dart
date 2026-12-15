import 'planning.dart';
import 'budget.dart';

enum PlanUsage { budget, activity }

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
    usage: PlanUsage.values.asNameMap()[json['usage']] ?? PlanUsage.budget,
    timingCertainty:
        TimingCertainty.values.asNameMap()[json['timingCertainty']] ??
        TimingCertainty.fixed,
    windowDays: json['windowDays'] as int? ?? 0,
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
}

final class PlanSemanticsView {
  PlanSemanticsView(Map<String, PlanSemantics> values)
    : _values = Map.unmodifiable(values);

  final Map<String, PlanSemantics> _values;

  PlanSemantics? of(String nodeId) => _values[nodeId];

  Iterable<PlanSemantics> get all => _values.values;
}
