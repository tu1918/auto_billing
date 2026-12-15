import '../../domain/derive_plan_budget.dart';
import '../../domain/model/evidence.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/plan_budget_rules.dart';
import '../session/ledger_session.dart';

/// 计划与预算唯一的写入入口。
///
/// 不同界面先形成同一种领域命令。这里不转调某个按界面命名的旧用例，也不修改
/// 账户事实，而是直接验证完整的候选计划树后写入一组事件。
final class PlanBudgetUseCase {
  const PlanBudgetUseCase({required this.session});

  final LedgerSession session;

  Future<PlanBudgetRef> create(CreatePlanBudget command) async {
    final ownAmountCents = command.ownAmountCents ?? command.amountCents;
    final title = command.title.trim();
    if (title.isEmpty) throw ArgumentError('计划名称不能为空');
    if (command.amountCents <= 0) {
      throw ArgumentError.value(
        command.amountCents,
        'amountCents',
        '预算额必须大于 0',
      );
    }
    if (ownAmountCents < 0 || ownAmountCents > command.amountCents) {
      throw ArgumentError('自己负责的额度必须在零和计划总额之间');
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
        amountCents: ownAmountCents,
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
            ownAmountCents: ownAmountCents,
            period: command.period,
            projection: command.projection,
          ),
        );
      });
    });
    return ref;
  }

  /// 修订节点本身，保留已经作出的分配和自己负责额度。
  ///
  /// 增加总额只会增加未分配额度；减少总额低于已有承诺，或新期间容纳不下子项时，
  /// 整个修订被拒绝。
  Future<void> revise(RevisePlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    final title = command.title.trim();
    if (title.isEmpty) throw ArgumentError('计划名称不能为空');
    if (command.amountCents <= 0) {
      throw ArgumentError('计划总额必须大于 0');
    }

    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final current = _requireNode(view, command.nodeId);
      final revised = PlanBudgetNode(
        id: current.id,
        parentId: current.parentId,
        title: title,
        direction: current.direction,
        amountCents: command.amountCents,
        ownAmountCents: view.ownAmountAt(current.id),
        period: command.period,
        projection: command.projection,
      );
      final candidate = _replaceNodes(view, [revised]);
      _validateTree(candidate);

      tx.append(
        (id, now) => PlanBudgetNodeRevised(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          node: revised,
          effectiveOn: effectiveOn,
        ),
      );
    });
  }

  /// 在自己直接负责和未分配之间移动额度，不改总额或子项。
  Future<void> setOwnShare(SetPlanBudgetOwnShare command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    if (command.ownAmountCents < 0) {
      throw ArgumentError('自己负责的额度不能小于 0');
    }
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final current = _requireNode(view, command.nodeId);
      final changed = _copyNode(
        current,
        ownAmountCents: command.ownAmountCents,
      );
      _validateTree(_replaceNodes(view, [changed]));

      tx.append(
        (id, now) => PlanBudgetOwnShareChanged(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          nodeId: current.id,
          ownAmountCents: command.ownAmountCents,
          effectiveOn: effectiveOn,
        ),
      );
    });
  }

  /// 一次决定调整父节点直接子项的额度。
  ///
  /// 可以只改一个子项来追加或收回，也可以同时改多个子项完成转移。净增加只能
  /// 来自父节点未分配额度，净减少自动回到父节点未分配额度。需要改变逐日安排
  /// 时，用 [PlanBudgetAllocationChange.withProjection] 让安排和额度一起生效。
  Future<void> rebalance(RebalancePlanBudget command) async {
    await session.run((tx) async {
      rebalanceWithin(tx, command);
    });
  }

  /// 在其他领域命令的同一事务里追加一次直接子项重分配。
  ///
  /// 调用者负责把它和产生原因的决定放进同一个 [LedgerSession.run]，这样内部
  /// 借用不会出现只记账、或只移动额度的半成品。
  void rebalanceWithin(LedgerTx tx, RebalancePlanBudget command) {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    if (command.children.isEmpty) {
      throw ArgumentError('重分配至少需要一个直接子项');
    }

    final view = derivePlanBudgetView(tx.evidence);
    final parent = _requireNode(view, command.parentId);
    final seen = <String>{};
    final changed = <PlanBudgetNode>[];

    for (final change in command.children) {
      if (!seen.add(change.childId)) {
        throw ArgumentError('同一次重分配不能重复指定子项 ${change.childId}');
      }
      if (change.amountCents <= 0) {
        throw ArgumentError('子计划的新额度必须大于 0');
      }
      final child = _requireNode(view, change.childId);
      if (child.parentId != parent.id) {
        throw ArgumentError('只能调整父节点的直接子项');
      }
      final nextOwn = change.ownAmountCents ?? view.ownAmountAt(child.id);
      if (nextOwn < 0 || nextOwn > change.amountCents) {
        throw ArgumentError('子计划自己负责的额度必须在零和新总额之间');
      }
      final ownChanged = view.ownAmountAt(child.id) != nextOwn;
      final nextProjection = change.changesProjection
          ? change.projection
          : child.projection;
      final amountChanged = child.amountCents != change.amountCents;
      final projectionChanged =
          change.changesProjection && child.projection != nextProjection;
      if (!amountChanged && !ownChanged && !projectionChanged) continue;

      changed.add(
        PlanBudgetNode(
          id: child.id,
          parentId: child.parentId,
          title: child.title,
          direction: child.direction,
          amountCents: change.amountCents,
          ownAmountCents: nextOwn,
          period: child.period,
          projection: nextProjection,
        ),
      );
    }
    if (changed.isEmpty) throw ArgumentError('重分配没有改变任何额度或投影');

    _validateTree(_replaceNodes(view, changed));
    final committed = List<PlanBudgetNode>.unmodifiable(changed);
    tx.append(
      (id, now) => PlanBudgetAllocationsRebalanced(
        id: id,
        deviceId: tx.deviceId,
        recordedAt: now,
        parentId: parent.id,
        children: committed,
        effectiveOn: effectiveOn,
      ),
    );
  }

  Future<void> seal(SealPlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      _requireNode(view, command.nodeId);
      final probe = PlanBudgetNodeClosed(
        id: '__plan_budget_lifecycle_probe__',
        deviceId: tx.deviceId,
        recordedAt: session.now,
        nodeId: command.nodeId,
        effectiveOn: effectiveOn,
      );
      _validateLifecycleTimeline(tx.evidence.apply(probe));
      tx.append(
        (id, now) => PlanBudgetNodeClosed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          nodeId: command.nodeId,
          effectiveOn: effectiveOn,
        ),
      );
    });
  }

  Future<void> reopen(ReopenPlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      _requireNode(view, command.nodeId);
      final probe = PlanBudgetNodeReopened(
        id: '__plan_budget_lifecycle_probe__',
        deviceId: tx.deviceId,
        recordedAt: session.now,
        nodeId: command.nodeId,
        effectiveOn: effectiveOn,
      );
      _validateLifecycleTimeline(tx.evidence.apply(probe));
      tx.append(
        (id, now) => PlanBudgetNodeReopened(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          nodeId: command.nodeId,
          effectiveOn: effectiveOn,
        ),
      );
    });
  }

  /// 从生效日起把节点及其子树移到另一个直接父节点或根层。
  ///
  /// 旧父节点同时释放该额度，新父节点必须拥有足够未分配额度。移动不增减节点
  /// 总额、自己负责额度或子项，也不触碰账户余额。
  Future<void> move(MovePlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    await session.run((tx) async {
      final viewOnDay = derivePlanBudgetViewOn(tx.evidence, effectiveOn);
      final node = _requireNode(viewOnDay, command.nodeId);
      if (node.parentId == command.newParentId) {
        throw ArgumentError('节点已经位于指定的父计划下');
      }
      final newParent = command.newParentId == null
          ? null
          : _requireNode(viewOnDay, command.newParentId!);
      if (newParent != null) {
        if (newParent.direction != node.direction) {
          throw ArgumentError('只能把计划移到同一方向的父计划下');
        }
        if (!newParent.period.contains(node.period)) {
          throw ArgumentError('新父计划的期间不能容纳当前计划');
        }
        var ancestor = newParent;
        while (true) {
          if (ancestor.id == node.id) {
            throw ArgumentError('不能把计划移动到自己的后代下面');
          }
          final parentId = ancestor.parentId;
          if (parentId == null) break;
          final next = viewOnDay.byId(parentId);
          if (next == null) break;
          ancestor = next;
        }
      }
      for (final op in tx.evidence.decisions) {
        if (op is! PlanBudgetAllocationsRebalanced) continue;
        final changeDay = planBudgetDay(op.effectiveOn ?? op.recordedAt);
        if (changeDay.isAfter(effectiveOn) &&
            op.parentId == node.parentId &&
            op.children.any((child) => child.id == node.id)) {
          throw ArgumentError('移动与已经安排的后续分配变更冲突');
        }
      }

      final probe = PlanBudgetNodeMoved(
        id: '__plan_budget_move_probe__',
        deviceId: tx.deviceId,
        recordedAt: session.now,
        nodeId: node.id,
        parentId: newParent?.id,
        effectiveOn: effectiveOn,
      );
      final candidate = tx.evidence.apply(probe);
      _validatePlanBudgetTimeline(candidate);
      final movedOnDay = derivePlanBudgetViewOn(candidate, effectiveOn);
      if (movedOnDay.byId(node.id)?.parentId != newParent?.id) {
        throw ArgumentError('移动与已经安排的后续计划变更冲突');
      }

      tx.append(
        (id, now) => PlanBudgetNodeMoved(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          nodeId: node.id,
          parentId: newParent?.id,
          effectiveOn: effectiveOn,
        ),
      );
    });
  }

  DateTime _effectiveDay(DateTime? requested) {
    final effectiveOn = planBudgetDay(requested ?? session.now);
    if (effectiveOn.isBefore(planBudgetDay(session.now))) {
      throw ArgumentError('生效日期不能早于今天');
    }
    return effectiveOn;
  }

  void _validateLifecycleTimeline(Evidence evidence) {
    final entries = <({DateTime day, int index, String nodeId, bool close})>[];
    for (final indexed in evidence.decisions.indexed) {
      final op = indexed.$2;
      switch (op) {
        case PlanBudgetNodeClosed(:final nodeId, :final effectiveOn):
          entries.add((
            day: planBudgetDay(effectiveOn),
            index: indexed.$1,
            nodeId: nodeId,
            close: true,
          ));
        case PlanBudgetNodeReopened(:final nodeId, :final effectiveOn):
          entries.add((
            day: planBudgetDay(effectiveOn),
            index: indexed.$1,
            nodeId: nodeId,
            close: false,
          ));
        default:
          break;
      }
    }
    entries.sort((left, right) {
      final byDay = left.day.compareTo(right.day);
      return byDay != 0 ? byDay : left.index.compareTo(right.index);
    });
    final closed = <String>{};
    for (final entry in entries) {
      if (entry.close) {
        if (!closed.add(entry.nodeId)) {
          throw ArgumentError('计划已经关闭，不能重复关闭');
        }
      } else if (!closed.remove(entry.nodeId)) {
        throw ArgumentError('计划尚未关闭，不能重新打开');
      }
    }
  }

  void _validatePlanBudgetTimeline(Evidence evidence) {
    final dates = <DateTime>{};
    for (final op in evidence.decisions) {
      final day = switch (op) {
        PlanBudgetNodeCreated(:final node) => planBudgetDay(node.period.start),
        PlanBudgetNodeRevised(:final effectiveOn) => planBudgetDay(
          effectiveOn ?? op.recordedAt,
        ),
        PlanBudgetOwnShareChanged(:final effectiveOn) => planBudgetDay(
          effectiveOn ?? op.recordedAt,
        ),
        PlanBudgetAllocationsRebalanced(:final effectiveOn) => planBudgetDay(
          effectiveOn ?? op.recordedAt,
        ),
        PlanBudgetNodeMoved(:final effectiveOn) => planBudgetDay(effectiveOn),
        _ => null,
      };
      if (day != null) dates.add(day);
    }
    dates.add(planBudgetDay(session.now));
    final ordered = dates.toList()..sort();
    for (final day in ordered) {
      _validateTree(derivePlanBudgetViewOn(evidence, day));
    }
    _validateTree(derivePlanBudgetView(evidence));
  }

  PlanBudgetNode _requireNode(PlanBudgetView view, String id) {
    final node = view.byId(id);
    if (node == null) {
      throw ArgumentError.value(id, 'nodeId', '计划预算不存在');
    }
    return node;
  }

  PlanBudgetView _replaceNodes(
    PlanBudgetView view,
    Iterable<PlanBudgetNode> replacements,
  ) {
    final nodes = {for (final node in view.nodes) node.id: node};
    for (final node in replacements) {
      nodes[node.id] = node;
    }
    return PlanBudgetView(nodes: nodes.values.toList(growable: false));
  }

  PlanBudgetNode _copyNode(
    PlanBudgetNode node, {
    required int ownAmountCents,
  }) => PlanBudgetNode(
    id: node.id,
    parentId: node.parentId,
    title: node.title,
    direction: node.direction,
    amountCents: node.amountCents,
    ownAmountCents: ownAmountCents,
    period: node.period,
    projection: node.projection,
  );

  void _validateTree(PlanBudgetView tree) {
    final issues = diagnosePlanBudget(tree);
    if (issues.isNotEmpty) {
      final issue = issues.first;
      throw ArgumentError('${issue.message}：${issue.nodeId}');
    }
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
          throw ArgumentError('逐日投影金额之和必须等于自己负责的额度');
        }
    }
  }
}
