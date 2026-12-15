import '../../domain/derive_plan_budget.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../session/ledger_session.dart';

/// 计划与预算唯一的创建入口。
///
/// 不同界面先形成同一种 [CreatePlanBudget]。这里不转调某个按界面命名的旧用例，
/// 而是直接验证计划树并写入计划预算节点。
final class PlanBudgetUseCase {
  const PlanBudgetUseCase({required this.session});

  final LedgerSession session;

  Future<PlanBudgetRef> create(CreatePlanBudget command) async {
    final title = command.title.trim();
    if (title.isEmpty) throw ArgumentError('计划名称不能为空');
    if (command.amountCents <= 0) {
      throw ArgumentError.value(
        command.amountCents,
        'amountCents',
        '预算额必须大于 0',
      );
    }

    late PlanBudgetRef ref;
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final parent = command.parentId == null
          ? null
          : view.byId(command.parentId!);
      if (command.parentId != null && parent == null) {
        throw ArgumentError.value(command.parentId, 'parentId', '父计划不存在');
      }
      if (parent != null) {
        if (parent.direction != command.direction) {
          throw ArgumentError('子计划必须与父计划属于同一方向');
        }
        if (!parent.period.contains(command.period)) {
          throw ArgumentError('子计划期间必须位于父计划期间内');
        }
        if (command.amountCents > view.availableAt(parent.id)) {
          throw ArgumentError('子计划额度超过父计划尚未分配的额度');
        }
      }

      final projection = command.projection ?? _inheritedFlat(parent, view);
      if (projection == null) {
        throw ArgumentError('根计划必须指定时间投影，或从父级平摊规则继承');
      }
      _validateProjection(
        projection: projection,
        amountCents: command.amountCents,
        period: command.period,
      );

      tx.append((id, now) {
        ref = PlanBudgetRef(id);
        return PlanBudgetNodeCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          node: PlanBudgetNode(
            id: id,
            parentId: parent?.id,
            title: title,
            direction: command.direction,
            amountCents: command.amountCents,
            period: command.period,
            projection: command.projection,
          ),
        );
      });
    });
    return ref;
  }

  PlanBudgetProjection? _inheritedFlat(
    PlanBudgetNode? parent,
    PlanBudgetView view,
  ) {
    PlanBudgetNode? current = parent;
    while (current != null) {
      final projection = current.projection;
      if (projection != null) {
        return projection is PlanBudgetStraightLineProjection
            ? projection
            : null;
      }
      current = current.parentId == null ? null : view.byId(current.parentId!);
    }
    return null;
  }

  void _validateProjection({
    required PlanBudgetProjection projection,
    required int amountCents,
    required PlanBudgetPeriod period,
  }) {
    switch (projection) {
      case PlanBudgetStraightLineProjection():
        return;
      case PlanBudgetByDayProjection(:final entries):
        if (entries.isEmpty) throw ArgumentError('逐日投影至少需要一天');
        final days = <DateTime>{};
        var total = 0;
        for (final entry in entries) {
          final day = planBudgetDay(entry.day);
          if (!days.add(day)) throw ArgumentError('逐日投影不能重复同一天');
          if (!period.containsDay(day)) {
            throw ArgumentError('逐日投影的日期必须位于计划期间内');
          }
          if (entry.amountCents <= 0) {
            throw ArgumentError('逐日投影金额必须大于 0');
          }
          total += entry.amountCents;
        }
        if (total != amountCents) {
          throw ArgumentError('逐日投影金额之和必须等于计划预算额');
        }
    }
  }
}
