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
  }) async {
    final category = _validateVersionInput(
      direction: direction,
      scope: scope,
      allocatedCents: allocatedCents,
      categoryId: categoryId,
    );
    final anchor = budgetPlanAnchor(period, anchorDate ?? session.now);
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
          anchorDate: anchor,
          version: BudgetPlanVersion(
            effectiveFrom: anchor,
            direction: direction,
            scope: scope,
            allocatedCents: allocatedCents,
            categoryId: category,
            rolloverPolicy: rolloverPolicy,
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
  }) async {
    final plan = _requirePlan(planId);
    final current = _versionAt(plan.versions, effectiveFrom);
    final nextDirection = direction ?? current.direction;
    final nextScope = scope ?? current.scope;
    final nextAllocated = allocatedCents ?? current.allocatedCents;
    final hasCategoryArgument = categoryId != null;
    final nextCategory = hasCategoryArgument
        ? categoryId
        : current.categoryId;
    final category = _validateVersionInput(
      direction: nextDirection,
      scope: nextScope,
      allocatedCents: nextAllocated,
      categoryId: nextCategory,
    );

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
        ) when opPlanId == planId:
          period ??= opPeriod;
          anchorDate ??= opAnchorDate;
          versions.add(version);
        case BudgetPlanRevised(
          planId: final opPlanId,
          :final version,
        ) when opPlanId == planId:
          versions.add(version);
        case BudgetPlanClosed(
          planId: final opPlanId,
          :final effectiveFrom,
        ) when opPlanId == planId:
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

BudgetPlanVersion _versionAt(
  List<BudgetPlanVersion> versions,
  DateTime at,
) => versions.lastWhere(
  (version) => !version.effectiveFrom.isAfter(at),
  orElse: () => versions.first,
);
