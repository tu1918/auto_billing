import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_saving.dart';
import '../../domain/derive_plan_semantics.dart';
import '../../domain/model/evidence.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_saving.dart';
import '../../domain/model/plan_semantics.dart';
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
    late PlanBudgetRef ref;
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final semantics = derivePlanSemantics(tx.evidence);
      final planning = _prepareCreate(
        view: view,
        semantics: semantics,
        command: command,
        forcedParentId: command.parentId,
      );

      final candidate = _replaceNodes(view, [
        ...planning.replacedNodes,
        planning.newNode,
      ]);
      _validateTree(candidate);

      for (final rebalance in planning.rebalances) {
        tx.append(
          (id, now) => PlanBudgetAllocationsRebalanced(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            parentId: rebalance.parentId,
            children: [rebalance.child],
            effectiveOn: _effectiveDay(null),
          ),
        );
      }
      tx.append((id, now) {
        ref = PlanBudgetRef(id);
        final node = planning.newNode;
        return PlanBudgetNodeCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          node: PlanBudgetNode(
            id: id,
            parentId: node.parentId,
            title: node.title,
            direction: node.direction,
            amountCents: node.amountCents,
            ownAmountCents: node.ownAmountCents,
            period: node.period,
            projection: node.projection,
          ),
        );
      });
    });
    return ref;
  }

  /// 动态预算：根节点和已经汇总好的直接子项在同一个事务里写入。
  Future<PlanBudgetRef> createTree(CreatePlanBudgetTree command) async {
    final rootOwn = command.root.ownAmountCents ?? command.root.amountCents;
    final title = command.root.title.trim();
    if (title.isEmpty) throw ArgumentError('计划名称不能为空');
    if (command.root.amountCents < 0) {
      throw ArgumentError('预算额不能小于 0');
    }
    if (rootOwn < 0 || rootOwn > command.root.amountCents) {
      throw ArgumentError('自己负责的额度必须在零和计划总额之间');
    }
    if (command.root.parentId != null) {
      throw ArgumentError('批量创建树的根节点必须是根计划');
    }
    var childTotal = 0;
    for (final child in command.children) {
      if (child.parentId != null) {
        throw ArgumentError('树的子项不能预先指定父节点');
      }
      if (child.direction != command.root.direction) {
        throw ArgumentError('子计划必须与父计划属于同一方向');
      }
      if (!command.root.period.contains(child.period)) {
        throw ArgumentError('子计划期间必须位于父计划期间内');
      }
      final own = child.ownAmountCents ?? child.amountCents;
      if (own <= 0 || own > child.amountCents) {
        throw ArgumentError('子项自己负责的额度必须大于 0 且不超过总额');
      }
      childTotal += child.amountCents;
    }
    if (rootOwn + childTotal > command.root.amountCents) {
      throw ArgumentError('子项合计超过根计划总额');
    }

    late PlanBudgetRef ref;
    await session.run((tx) async {
      const rootId = '__tree_root__';
      final rootProjection = command.root.projection;
      if (rootProjection == null) {
        throw ArgumentError('根计划必须指定时间投影');
      }
      _validateProjection(
        projection: rootProjection,
        amountCents: rootOwn,
        period: command.root.period,
      );
      final rootNode = PlanBudgetNode(
        id: rootId,
        title: title,
        direction: command.root.direction,
        amountCents: command.root.amountCents,
        ownAmountCents: rootOwn,
        period: command.root.period,
        projection: rootProjection,
      );
      final childNodes = <PlanBudgetNode>[];
      for (final (index, child) in command.children.indexed) {
        final own = child.ownAmountCents ?? child.amountCents;
        final projection =
            child.projection ??
            (rootProjection is PlanBudgetStraightLineProjection
                ? rootProjection
                : null);
        if (projection == null) {
          throw ArgumentError('子项没有可继承的平摊投影');
        }
        _validateProjection(
          projection: projection,
          amountCents: own,
          period: child.period,
        );
        childNodes.add(
          PlanBudgetNode(
            id: '__tree_child_${index}__',
            parentId: rootId,
            title: child.title.trim(),
            direction: child.direction,
            amountCents: child.amountCents,
            ownAmountCents: own,
            period: child.period,
            projection: child.projection,
          ),
        );
      }
      _validateTree(PlanBudgetView(nodes: [rootNode, ...childNodes]));

      late String rootRef;
      tx.append((id, now) {
        rootRef = id;
        ref = PlanBudgetRef(id);
        return PlanBudgetNodeCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          node: PlanBudgetNode(
            id: id,
            title: title,
            direction: command.root.direction,
            amountCents: command.root.amountCents,
            ownAmountCents: rootOwn,
            period: command.root.period,
            projection: rootProjection,
          ),
        );
      });
      for (final child in childNodes) {
        tx.append(
          (id, now) => PlanBudgetNodeCreated(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            node: PlanBudgetNode(
              id: id,
              parentId: rootRef,
              title: child.title,
              direction: child.direction,
              amountCents: child.amountCents,
              ownAmountCents: child.ownAmountCents,
              period: child.period,
              projection: child.projection,
            ),
          ),
        );
      }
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
    if (command.amountCents < 0) {
      throw ArgumentError('计划总额不能小于 0');
    }

    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final current = _requireNode(view, command.nodeId);
      final ownAmountCents =
          command.ownAmountCents ?? view.ownAmountAt(current.id);
      if (ownAmountCents < 0 || ownAmountCents > command.amountCents) {
        throw ArgumentError('自己负责的额度必须在零和计划总额之间');
      }
      final revised = PlanBudgetNode(
        id: current.id,
        parentId: current.parentId,
        title: title,
        direction: current.direction,
        amountCents: command.amountCents,
        ownAmountCents: ownAmountCents,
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

  /// 关闭节点及其全部后代。预算删除按子树处理，避免留下孤儿明细。
  Future<int> sealTree(SealPlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    var closed = 0;
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final root = _requireNode(view, command.nodeId);
      final lifecycle = derivePlanBudgetLifecycleView(
        evidence: tx.evidence,
        day: effectiveOn,
      );
      final ids = <String>[];
      final pending = <PlanBudgetNode>[root];
      while (pending.isNotEmpty) {
        final node = pending.removeLast();
        ids.add(node.id);
        pending.addAll(view.childrenOf(node.id));
      }
      for (final id in ids) {
        if (!lifecycle.isActive(view, id)) continue;
        closed++;
        tx.append(
          (opId, now) => PlanBudgetNodeClosed(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: id,
            effectiveOn: effectiveOn,
          ),
        );
      }
    });
    return closed;
  }

  /// 永久删除节点及其子树：先封存仍在形成计划的节点，再从计划树移除。
  ///
  /// 删除后节点不再出现在任何计划列表里；已经发生的流水与结算记录不动。
  ///
  /// 子树里的攒钱计划占用的来源预算一并在同一次提交里释放：来源计划还在的，
  /// 把占用的金额加回它的总额与自己负责额度；来源计划已经结束（已封存 / 已删
  /// 除）的原地释放，金额留在资金池。
  Future<int> deleteTree(SealPlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    var closed = 0;
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final root = _requireNode(view, command.nodeId);
      final lifecycle = derivePlanBudgetLifecycleView(
        evidence: tx.evidence,
        day: effectiveOn,
      );
      final ids = <String>[];
      final pending = <PlanBudgetNode>[root];
      while (pending.isNotEmpty) {
        final node = pending.removeLast();
        ids.add(node.id);
        pending.addAll(view.childrenOf(node.id));
      }
      final releases = _savingBudgetReleases(
        evidence: tx.evidence,
        view: view,
        deletedIds: ids.toSet(),
        closedNodeIds: lifecycle.closedNodeIds,
      );
      for (final node in releases) {
        tx.append(
          (opId, now) => PlanBudgetNodeRevised(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            node: node,
            effectiveOn: effectiveOn,
          ),
        );
      }
      for (final id in ids) {
        if (!lifecycle.isActive(view, id)) continue;
        closed++;
        tx.append(
          (opId, now) => PlanBudgetNodeClosed(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: id,
            effectiveOn: effectiveOn,
          ),
        );
      }
      tx.append(
        (opId, now) => PlanBudgetNodeDeleted(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          nodeId: root.id,
        ),
      );
    });
    return closed;
  }

  /// 删除攒钱计划时要释放的来源预算额度。
  ///
  /// 来源为支出预算的存入都消耗过对应计划的总额与自己负责额度，删除攒钱计划
  /// 时按来源净额加回：
  /// - 来源计划还在（未封存、也不在被删子树里）：加回总额与自己负责额度；
  /// - 来源计划已经结束（已封存 / 已删除 / 同批被删）：原地释放，金额留在资金
  ///   池，不再写回一个已经结束的计划；
  /// - 加回会撑破父计划分配等树约束时同样原地释放，宁可留在资金池也不让删除
  ///   失败。
  List<PlanBudgetNode> _savingBudgetReleases({
    required Evidence evidence,
    required PlanBudgetView view,
    required Set<String> deletedIds,
    required Set<String> closedNodeIds,
  }) {
    final saving = derivePlanSavingLedger(
      evidence,
      derivePlanSemantics(evidence),
    );
    final occupied = <String, int>{};
    for (final id in deletedIds) {
      for (final record in saving.recordsOf(id)) {
        if (record.source.kind != PlanSavingSourceKind.budget) continue;
        final ref = record.source.refId;
        if (ref == null) continue;
        occupied[ref] = (occupied[ref] ?? 0) + record.deltaCents;
      }
    }
    final releases = <PlanBudgetNode>[];
    var candidate = view;
    for (final entry in occupied.entries) {
      final amount = entry.value;
      if (amount <= 0) continue;
      final source = view.byId(entry.key);
      if (source == null || deletedIds.contains(source.id)) continue;
      if (closedNodeIds.contains(source.id)) continue;
      final revised = PlanBudgetNode(
        id: source.id,
        parentId: source.parentId,
        title: source.title,
        direction: source.direction,
        amountCents: source.amountCents + amount,
        ownAmountCents: view.ownAmountAt(source.id) + amount,
        period: source.period,
        projection: source.projection,
      );
      final next = _replaceNodes(candidate, [revised]);
      if (diagnosePlanBudget(next).isNotEmpty) continue;
      candidate = next;
      releases.add(revised);
    }
    return releases;
  }

  /// 重新启用节点及其子树里仍处于封存状态的成员。
  Future<int> reopenTree(ReopenPlanBudget command) async {
    final effectiveOn = _effectiveDay(command.effectiveOn);
    var reopened = 0;
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final root = _requireNode(view, command.nodeId);
      final lifecycle = derivePlanBudgetLifecycleView(
        evidence: tx.evidence,
        day: effectiveOn,
      );
      final ids = <String>[];
      final pending = <PlanBudgetNode>[root];
      while (pending.isNotEmpty) {
        final node = pending.removeLast();
        ids.add(node.id);
        pending.addAll(view.childrenOf(node.id));
      }
      for (final id in ids) {
        if (!lifecycle.closedNodeIds.contains(id)) continue;
        reopened++;
        tx.append(
          (opId, now) => PlanBudgetNodeReopened(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: id,
            effectiveOn: effectiveOn,
          ),
        );
      }
    });
    return reopened;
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

  _PlannedCreate _prepareCreate({
    required PlanBudgetView view,
    required PlanSemanticsView semantics,
    required CreatePlanBudget command,
    required String? forcedParentId,
  }) {
    final ownAmountCents = command.ownAmountCents ?? command.amountCents;
    final title = command.title.trim();
    if (title.isEmpty) throw ArgumentError('计划名称不能为空');
    if (command.amountCents < 0) {
      throw ArgumentError.value(
        command.amountCents,
        'amountCents',
        '预算额不能小于 0',
      );
    }
    if (ownAmountCents < 0 || ownAmountCents > command.amountCents) {
      throw ArgumentError('自己负责的额度必须在零和计划总额之间');
    }
    final parent = forcedParentId == null ? null : view.byId(forcedParentId);
    if (forcedParentId != null && parent == null) {
      throw ArgumentError.value(forcedParentId, 'parentId', '父计划不存在');
    }
    if (parent != null) {
      if (parent.direction != command.direction) {
        throw ArgumentError('子计划必须与父计划属于同一方向');
      }
      if (!parent.period.contains(command.period)) {
        throw ArgumentError('子计划期间必须位于父计划期间内');
      }
      // 明细是一笔待收 / 待支出，本身就是叶子，不能再往下挂东西。
      if (semantics.of(parent.id)?.usage == PlanUsage.detail) {
        throw ArgumentError('明细是一笔待收待支出，不能再往下加计划');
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

    final newNode = PlanBudgetNode(
      id: '__new_plan_budget__',
      parentId: parent?.id,
      title: title,
      direction: command.direction,
      amountCents: command.amountCents,
      ownAmountCents: ownAmountCents,
      period: command.period,
      projection: command.projection,
    );
    if (parent == null) {
      return _PlannedCreate(newNode: newNode);
    }

    final available = view.availableAt(parent.id);
    if (command.amountCents <= available) {
      return _PlannedCreate(newNode: newNode);
    }
    if (!command.fundFromAncestors) {
      throw ArgumentError('子计划额度超过父计划尚未分配的额度');
    }

    final path = <PlanBudgetNode>[];
    PlanBudgetNode? cursor = parent;
    while (cursor != null) {
      path.add(cursor);
      cursor = cursor.parentId == null ? null : view.byId(cursor.parentId!);
    }
    final extraByNode = <String, int>{};
    var remaining = command.amountCents - available;

    int effectiveAmount(PlanBudgetNode node) =>
        node.amountCents + (extraByNode[node.id] ?? 0);
    int effectiveAvailable(PlanBudgetNode node) {
      final allocated = view
          .childrenOf(node.id)
          .fold<int>(0, (sum, child) => sum + effectiveAmount(child));
      return effectiveAmount(node) - view.ownAmountAt(node.id) - allocated;
    }

    for (var index = 1; index < path.length && remaining > 0; index++) {
      final lender = path[index];
      final lendable = effectiveAvailable(lender);
      if (lendable <= 0) continue;
      final take = remaining < lendable ? remaining : lendable;
      // 把这一层让出的额度沿路径逐级传下去。
      for (var childIndex = 0; childIndex < index; childIndex++) {
        extraByNode[path[childIndex].id] =
            (extraByNode[path[childIndex].id] ?? 0) + take;
      }
      remaining -= take;
    }
    if (remaining > 0) {
      throw ArgumentError('父计划及上层预算都没有足够的未分配额度');
    }

    final replaced = <PlanBudgetNode>[];
    final rebalances = <_PlannedRebalance>[];
    for (var index = path.length - 1; index >= 0; index--) {
      final node = path[index];
      final extra = extraByNode[node.id] ?? 0;
      if (extra <= 0) continue;
      final changed = _nodeWithAmount(node, node.amountCents + extra);
      replaced.add(changed);
      final parentId = node.parentId;
      if (parentId == null) continue;
      rebalances.add(_PlannedRebalance(parentId: parentId, child: changed));
    }
    return _PlannedCreate(
      newNode: newNode,
      replacedNodes: replaced,
      rebalances: rebalances,
    );
  }

  PlanBudgetNode _nodeWithAmount(PlanBudgetNode node, int amountCents) =>
      PlanBudgetNode(
        id: node.id,
        parentId: node.parentId,
        title: node.title,
        direction: node.direction,
        amountCents: amountCents,
        ownAmountCents: node.ownAmountCents,
        period: node.period,
        projection: node.projection,
      );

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

final class _PlannedCreate {
  const _PlannedCreate({
    required this.newNode,
    this.replacedNodes = const [],
    this.rebalances = const [],
  });

  final PlanBudgetNode newNode;
  final List<PlanBudgetNode> replacedNodes;
  final List<_PlannedRebalance> rebalances;
}

final class _PlannedRebalance {
  const _PlannedRebalance({required this.parentId, required this.child});

  final String parentId;
  final PlanBudgetNode child;
}
