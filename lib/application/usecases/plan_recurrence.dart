import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_recurrence.dart';
import '../../domain/model/category.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../session/ledger_session.dart';

final class PlanRecurrenceUseCase {
  const PlanRecurrenceUseCase({required this.session});

  final LedgerSession session;

  Future<String> create(CreatePlanRecurrence command) async {
    final title = _title(command.title);
    final ownAmountCents = command.ownAmountCents ?? command.amountCents;
    _validateTemplate(
      direction: command.direction,
      amountCents: command.amountCents,
      ownAmountCents: ownAmountCents,
      interval: command.interval,
      anchorDate: command.anchorDate,
      endingOn: command.endingOn,
      maxOccurrences: command.maxOccurrences,
      defaults: command.defaults,
    );
    final anchor = planBudgetDay(command.anchorDate);
    final endingOn = command.endingOn == null
        ? null
        : planBudgetDay(command.endingOn!);
    var created = '';
    await session.run((tx) async {
      tx.append((id, now) {
        created = id;
        return PlanRecurrenceRuleCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          rule: PlanRecurrenceRule(
            id: id,
            title: title,
            direction: command.direction,
            amountCents: command.amountCents,
            ownAmountCents: ownAmountCents,
            unit: command.unit,
            interval: command.interval,
            anchorDate: anchor,
            endingOn: endingOn,
            maxOccurrences: command.maxOccurrences,
            placement: command.placement,
            effectiveFrom: anchor,
            defaults: command.defaults,
          ),
        );
      });
    });
    return created;
  }

  /// 修订只影响生效日开始的尚未物化期次，周期锚点和间隔保持不变。
  Future<void> revise(RevisePlanRecurrence command) async {
    final title = _title(command.title);
    final effectiveFrom = _futureDay(command.effectiveFrom);
    final endingOn = command.endingOn == null
        ? null
        : planBudgetDay(command.endingOn!);
    await session.run((tx) async {
      final view = derivePlanRecurrenceView(tx.evidence);
      final current = view.byId(command.ruleId);
      if (current == null) throw ArgumentError('周期规则不存在');
      if (view.stoppedOn.containsKey(command.ruleId)) {
        throw ArgumentError('已经停止的周期规则不能再修订');
      }
      if (effectiveFrom.isBefore(current.effectiveFrom) ||
          effectiveFrom.isBefore(planBudgetDay(current.anchorDate))) {
        throw ArgumentError('修订生效日不能早于上一版模板或周期锚点');
      }
      _validateTemplate(
        direction: current.direction,
        amountCents: command.amountCents,
        ownAmountCents: command.ownAmountCents,
        interval: current.interval,
        anchorDate: current.anchorDate,
        endingOn: endingOn,
        maxOccurrences: command.maxOccurrences,
        defaults: command.defaults,
      );
      tx.append(
        (id, now) => PlanRecurrenceRuleRevised(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          rule: PlanRecurrenceRule(
            id: current.id,
            title: title,
            direction: current.direction,
            amountCents: command.amountCents,
            ownAmountCents: command.ownAmountCents,
            unit: current.unit,
            interval: current.interval,
            anchorDate: current.anchorDate,
            endingOn: endingOn,
            maxOccurrences: command.maxOccurrences,
            placement: command.placement,
            effectiveFrom: effectiveFrom,
            defaults: command.defaults,
          ),
        ),
      );
    });
  }

  Future<void> stop(StopPlanRecurrence command) async {
    final effectiveOn = _futureDay(command.effectiveOn);
    await session.run((tx) async {
      final view = derivePlanRecurrenceView(tx.evidence);
      final current = view.byId(command.ruleId);
      if (current == null) throw ArgumentError('周期规则不存在');
      if (view.stoppedOn.containsKey(command.ruleId)) {
        throw ArgumentError('周期规则已经停止');
      }
      if (effectiveOn.isBefore(current.effectiveFrom)) {
        throw ArgumentError('停止日期不能早于当前模板的生效日期');
      }
      tx.append(
        (id, now) => PlanRecurrenceRuleStopped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: current.id,
          effectiveOn: effectiveOn,
        ),
      );
    });
  }

  /// 停止规则，并把生效日起尚未结算的已物化期次一并封存。
  ///
  /// 删除一条周期事件时使用；历史期次和已结算事实不受影响。
  Future<int> stopAndCloseFuture({
    required String ruleId,
    required DateTime effectiveOn,
  }) async {
    final day = _futureDay(effectiveOn);
    var closed = 0;
    await session.run((tx) async {
      final recurrence = derivePlanRecurrenceView(tx.evidence);
      final current = recurrence.byId(ruleId);
      if (current == null) throw ArgumentError('周期规则不存在');
      if (recurrence.stoppedOn.containsKey(ruleId)) {
        throw ArgumentError('周期规则已经停止');
      }
      if (day.isBefore(current.effectiveFrom) ||
          day.isBefore(planBudgetDay(current.anchorDate))) {
        throw ArgumentError('停止日期不能早于当前模板的生效日期');
      }
      tx.append(
        (id, now) => PlanRecurrenceRuleStopped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          effectiveOn: day,
        ),
      );
      final tree = derivePlanBudgetView(tx.evidence);
      final lifecycle = derivePlanBudgetLifecycleView(
        evidence: tx.evidence,
        day: day,
      );
      for (final occurrence in recurrence.occurrencesOf(ruleId)) {
        if (occurrence.period.start.isBefore(day)) continue;
        if (!lifecycle.isActive(tree, occurrence.nodeId)) continue;
        closed++;
        tx.append(
          (id, now) => PlanBudgetNodeClosed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: occurrence.nodeId,
            effectiveOn: day,
          ),
        );
      }
    });
    return closed;
  }

  /// 删除一条周期规则：未停止的先停止并关闭未来未结算期次，再把规则从
  /// 规则列表里隐藏。已经发生的期次、结算记录与流水都不受影响。
  ///
  /// 已经停止的规则同样可以删除；重复删除会被拒绝。
  Future<void> deleteRule({
    required String ruleId,
    required DateTime effectiveOn,
  }) async {
    final view = session.planRecurrences;
    final rule = view.byId(ruleId);
    if (rule == null) throw ArgumentError('周期规则不存在');
    if (!view.stoppedOn.containsKey(ruleId)) {
      final anchor = planBudgetDay(rule.anchorDate);
      final effective = planBudgetDay(rule.effectiveFrom);
      var day = planBudgetDay(effectiveOn);
      if (day.isBefore(effective)) day = effective;
      if (day.isBefore(anchor)) day = anchor;
      await stopAndCloseFuture(ruleId: ruleId, effectiveOn: day);
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanRecurrenceRuleDeleted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
        ),
      );
    });
  }

  /// 把每条规则截至 [throughDay] 开始且尚未生成的期次一次补齐。
  ///
  /// 列表与日历只渲染节点、不渲染规则，所以读某个区间之前要先保证该区间的
  /// 期次都已经物化。物化按 key 去重，重复调用不会重复生成。
  Future<int> materializeAllThrough(DateTime throughDay) async {
    var created = 0;
    for (final rule in session.planRecurrences.visibleRules) {
      created += await materialize(
        MaterializePlanRecurrence(ruleId: rule.id, throughDay: throughDay),
      );
    }
    return created;
  }

  /// 把截至 [throughDay] 开始且尚未生成的期次一次物化为普通预算节点。
  Future<int> materialize(MaterializePlanRecurrence command) async {
    var createdCount = 0;
    await session.run((tx) async {
      final recurrence = derivePlanRecurrenceView(tx.evidence);
      final current = recurrence.byId(command.ruleId);
      if (current == null) throw ArgumentError('周期规则不存在');
      final existing = {
        for (final occurrence in recurrence.occurrencesOf(current.id))
          occurrence.key,
      };
      final pending = <({PlanRecurrenceSlot slot, PlanRecurrenceRule rule})>[];
      for (final slot in planRecurrenceSlots(current, command.throughDay)) {
        if (existing.contains(slot.key)) continue;
        if (recurrence.isStoppedOn(current.id, slot.period.start)) continue;
        final version = recurrence.versionAt(current.id, slot.period.start);
        if (version == null) continue;
        pending.add((slot: slot, rule: version));
      }
      if (pending.isEmpty) return;

      final nodeIds = <String, String>{};
      for (final item in pending) {
        final rule = item.rule;
        tx.append((id, now) {
          nodeIds[item.slot.key] = id;
          return PlanBudgetNodeCreated(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            node: PlanBudgetNode(
              id: id,
              title: rule.title,
              direction: rule.direction,
              amountCents: rule.amountCents,
              ownAmountCents: rule.ownAmountCents,
              period: item.slot.period,
              projection: _projectionFor(rule, item.slot.period.start),
            ),
          );
        });
      }
      for (final item in pending) {
        final rule = item.rule;
        tx.append(
          (id, now) => PlanSemanticsChanged(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            semantics: PlanSemantics(
              nodeId: nodeIds[item.slot.key]!,
              categoryId: rule.defaults.categoryId,
              counterpartyId: rule.defaults.counterpartyId,
              preferredAccountId: rule.defaults.preferredAccountId,
              commitment: rule.defaults.commitment,
              rolloverPolicy: rule.defaults.rolloverPolicy,
              dailyPacingEnabled: rule.defaults.dailyPacingEnabled,
              dailyPaceCents: rule.defaults.dailyPaceCents,
              usage: rule.defaults.usage,
              timingCertainty: rule.defaults.timingCertainty,
              windowDays: rule.defaults.windowDays,
              sourceTxnId: rule.defaults.sourceTxnId,
              savingPlan: rule.defaults.savingPlan,
              baselineCents: rule.defaults.baselineCents,
            ),
          ),
        );
      }
      tx.append(
        (id, now) => PlanRecurrenceMaterialized(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: current.id,
          occurrences: [
            for (final item in pending)
              PlanRecurrenceOccurrence(
                index: item.slot.index,
                key: item.slot.key,
                nodeId: nodeIds[item.slot.key]!,
                period: item.slot.period,
              ),
          ],
        ),
      );
      createdCount = pending.length;
    });
    return createdCount;
  }

  String _title(String value) {
    final title = value.trim();
    if (title.isEmpty) throw ArgumentError('周期计划名称不能为空');
    return title;
  }

  PlanBudgetProjection _projectionFor(
    PlanRecurrenceRule rule,
    DateTime start,
  ) => switch (rule.placement) {
    PlanRecurrencePlacement.spread => const PlanBudgetStraightLineProjection(),
    PlanRecurrencePlacement.onStartDay => PlanBudgetByDayProjection(
      entries: rule.ownAmountCents == 0
          ? const []
          : [
              PlanBudgetAmountOnDay(
                day: start,
                amountCents: rule.ownAmountCents,
              ),
            ],
    ),
  };

  DateTime _futureDay(DateTime value) {
    final day = planBudgetDay(value);
    if (day.isBefore(planBudgetDay(session.now))) {
      throw ArgumentError('生效日期不能早于今天');
    }
    return day;
  }

  void _validateTemplate({
    required PlanBudgetDirection direction,
    required int amountCents,
    required int ownAmountCents,
    required int interval,
    required DateTime anchorDate,
    required DateTime? endingOn,
    required int? maxOccurrences,
    required PlanRecurrenceDefaults defaults,
  }) {
    if (amountCents <= 0) throw ArgumentError('周期计划金额必须大于 0');
    if (ownAmountCents < 0 || ownAmountCents > amountCents) {
      throw ArgumentError('自己负责额度必须在零和周期计划金额之间');
    }
    if (interval < 1) throw ArgumentError('周期间隔必须不小于 1');
    final anchor = planBudgetDay(anchorDate);
    if (endingOn != null && planBudgetDay(endingOn).isBefore(anchor)) {
      throw ArgumentError('结束日期不能早于开始日期');
    }
    if (maxOccurrences != null && maxOccurrences < 1) {
      throw ArgumentError('最多生成次数必须大于 0');
    }

    final category = defaults.categoryId == null
        ? null
        : session.view.categories.byId(defaults.categoryId);
    if (defaults.categoryId != null && category == null) {
      throw ArgumentError('周期计划的分类不存在');
    }
    final expectedKind = direction == PlanBudgetDirection.inflow
        ? CategoryKind.income
        : CategoryKind.expense;
    if (category != null && category.kind != expectedKind) {
      throw ArgumentError('周期计划的分类方向不一致');
    }
    if (defaults.counterpartyId != null &&
        session.view.parties.byId(defaults.counterpartyId) == null) {
      throw ArgumentError('周期计划的往来对象不存在');
    }
    if (defaults.preferredAccountId != null &&
        !session.view.accounts.any(
          (account) => account.id == defaults.preferredAccountId,
        )) {
      throw ArgumentError('周期计划的首选账户不存在');
    }
    if (defaults.dailyPaceCents != null && defaults.dailyPaceCents! <= 0) {
      throw ArgumentError('目标日均节奏必须大于 0');
    }
  }
}
