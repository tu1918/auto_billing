import '../../domain/model/budget.dart';
import '../../domain/model/category.dart';
import '../../domain/model/op.dart';
import '../../domain/model/planning.dart';
import '../session/ledger_session.dart';

final class BudgetUseCase {
  const BudgetUseCase({required this.session});

  final LedgerSession session;

  Future<String> create({
    required PlanDirection direction,
    required BudgetPeriodUnit period,
    required BudgetScope scope,
    required int allocatedCents,
    String? categoryId,
    DateTime? anchorDate,
    BudgetRolloverPolicy rolloverPolicy = BudgetRolloverPolicy.none,
    int periodInterval = 1,
    bool customPeriod = false,
    bool dailyPacingEnabled = true,
    int? dailyPaceCents,
    bool incomeLinked = false,
  }) async {
    if (periodInterval < 1) {
      throw ArgumentError.value(
        periodInterval,
        'periodInterval',
        '周期间隔必须不小于 1',
      );
    }
    final category = _validateVersionInput(
      direction: direction,
      scope: scope,
      allocatedCents: allocatedCents,
      categoryId: categoryId,
    );
    if (incomeLinked &&
        (direction != PlanDirection.outflow || scope != BudgetScope.total)) {
      throw ArgumentError('收入联动只适用于支出类总预算');
    }
    // 预设周期对齐日历边界；自定义周期保留锚点日（如每月 25 号）。
    final raw = anchorDate ?? session.now;
    final anchor = customPeriod
        ? DateTime(raw.year, raw.month, raw.day)
        : budgetPlanAnchor(period, raw);
    late String planId;
    await session.run((tx) async {
      tx.append((id, now) {
        planId = id;
        return BudgetPlanCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: id,
          period: period,
          periodInterval: periodInterval,
          anchorDate: anchor,
          version: BudgetPlanVersion(
            effectiveFrom: anchor,
            direction: direction,
            scope: scope,
            allocatedCents: allocatedCents,
            categoryId: category,
            rolloverPolicy: rolloverPolicy,
            dailyPacingEnabled: dailyPacingEnabled,
            dailyPaceCents: dailyPaceCents,
            incomeLinked: incomeLinked,
          ),
        );
      });
    });
    return planId;
  }

  Future<void> revise({
    required String planId,
    required DateTime effectiveFrom,
    int? allocatedCents,
    PlanDirection? direction,
    BudgetScope? scope,
    String? categoryId,
    BudgetRolloverPolicy? rolloverPolicy,
    DateTime? endDate,
    bool? dailyPacingEnabled,

    /// 目标日均节奏。null = 保持不变；0 = 清除节奏模式；> 0 = 设置。
    int? dailyPaceCents,
    bool? incomeLinked,
  }) async {
    final plan = _requirePlan(planId);
    final current = _versionAt(plan.versions, effectiveFrom);
    final nextDirection = direction ?? current.direction;
    final nextScope = scope ?? current.scope;
    final nextAllocated = allocatedCents ?? current.allocatedCents;
    final nextIncomeLinked = incomeLinked ?? current.incomeLinked;
    final hasCategoryArgument = categoryId != null;
    final nextCategory = hasCategoryArgument ? categoryId : current.categoryId;
    final category = _validateVersionInput(
      direction: nextDirection,
      scope: nextScope,
      allocatedCents: nextAllocated,
      categoryId: nextCategory,
    );
    if (nextIncomeLinked &&
        (nextDirection != PlanDirection.outflow ||
            nextScope != BudgetScope.total)) {
      throw ArgumentError('收入联动只适用于支出类总预算');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => BudgetPlanRevised(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
          version: BudgetPlanVersion(
            effectiveFrom: effectiveFrom,
            direction: nextDirection,
            scope: nextScope,
            allocatedCents: nextAllocated,
            categoryId: category,
            rolloverPolicy: rolloverPolicy ?? current.rolloverPolicy,
            endDate: endDate ?? current.endDate,
            dailyPacingEnabled:
                dailyPacingEnabled ?? current.dailyPacingEnabled,
            dailyPaceCents: dailyPaceCents == null
                ? current.dailyPaceCents
                : (dailyPaceCents <= 0 ? null : dailyPaceCents),
            incomeLinked: nextIncomeLinked,
          ),
        ),
      );
    });
  }

  Future<void> close(String planId, {required DateTime effectiveFrom}) async {
    _requirePlan(planId);
    await session.run((tx) async {
      tx.append(
        (id, now) => BudgetPlanClosed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
          effectiveFrom: effectiveFrom,
        ),
      );
    });
  }

  String? _validateVersionInput({
    required PlanDirection direction,
    required BudgetScope scope,
    required int allocatedCents,
    required String? categoryId,
  }) {
    if (allocatedCents < 0) throw ArgumentError('预算不能为负');
    final category = _optional(categoryId);
    if (scope == BudgetScope.total && category != null) {
      throw ArgumentError('总预算不能指定类目');
    }
    if (scope == BudgetScope.category && category == null) {
      throw ArgumentError('类目预算必须指定类目');
    }
    if (category != null) {
      final node = session.view.categories.byId(category);
      if (node == null || session.view.categories.isArchived(category)) {
        throw ArgumentError('类目不存在或已停用');
      }
      final expected = direction == PlanDirection.inflow
          ? CategoryKind.income
          : CategoryKind.expense;
      if (node.kind != expected) throw ArgumentError('类目方向不一致');
    }
    return category;
  }

  ({
    BudgetPeriodUnit period,
    DateTime anchorDate,
    List<BudgetPlanVersion> versions,
    DateTime? stoppedFrom,
  })
  _requirePlan(String planId) {
    BudgetPeriodUnit? period;
    DateTime? anchorDate;
    final versions = <BudgetPlanVersion>[];
    DateTime? stoppedFrom;
    for (final op in session.evidence.decisions) {
      switch (op) {
        case BudgetPlanCreated(
              planId: final opPlanId,
              period: final opPeriod,
              anchorDate: final opAnchorDate,
              :final version,
            )
            when opPlanId == planId:
          period ??= opPeriod;
          anchorDate ??= opAnchorDate;
          versions.add(version);
        case BudgetPlanRevised(planId: final opPlanId, :final version)
            when opPlanId == planId:
          versions.add(version);
        case BudgetPlanClosed(planId: final opPlanId, :final effectiveFrom)
            when opPlanId == planId:
          stoppedFrom = effectiveFrom;
        default:
          break;
      }
    }
    final resolvedPeriod = period;
    final resolvedAnchor = anchorDate;
    if (resolvedPeriod == null || resolvedAnchor == null || versions.isEmpty) {
      throw ArgumentError('预算计划不存在');
    }
    versions.sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    return (
      period: resolvedPeriod,
      anchorDate: resolvedAnchor,
      versions: List.unmodifiable(versions),
      stoppedFrom: stoppedFrom,
    );
  }

  String? _optional(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }
}

BudgetPlanVersion _versionAt(List<BudgetPlanVersion> versions, DateTime at) =>
    versions.lastWhere(
      (version) => !version.effectiveFrom.isAfter(at),
      orElse: () => versions.first,
    );
