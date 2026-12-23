import '../../core/money.dart';
import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_saving.dart';
import '../../domain/derive_plan_semantics.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_saving.dart';
import '../../domain/model/plan_semantics.dart';
import '../session/ledger_session.dart';
import 'plan_budget.dart';

/// 记录目标账户的一笔存入 / 调出明细。
///
/// 已攒金额不是独立字段，而是这些明细的合计；每笔都留下来源、发生日和触发方式。
final class PlanSavingUseCase {
  const PlanSavingUseCase({required this.session});

  final LedgerSession session;

  Future<String> record({
    required String goalId,
    required int deltaCents,
    required DateTime occurredOn,
    PlanSavingSource source = const PlanSavingSource.freeFunds(),
    String? note,
    String? ledgerTxnId,
    PlanSavingTrigger trigger = PlanSavingTrigger.manual,
  }) async {
    if (deltaCents == 0) throw ArgumentError('留存变动金额不能为 0');
    late String createdId;
    await session.run((tx) async {
      final budget = derivePlanBudgetView(tx.evidence);
      final node = budget.byId(goalId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final semantics = derivePlanSemantics(tx.evidence);
      final policy = semantics.of(goalId);
      if (policy == null || policy.usage != PlanUsage.goal) {
        throw ArgumentError('只有专项目标可以记录留存明细');
      }
      final saved = derivePlanSavingLedger(
        tx.evidence,
        semantics,
      ).savedCentsOf(goalId);
      if (saved + deltaCents < 0) throw ArgumentError('调出金额不能超过已攒金额');
      _validateSource(source);
      final cleanNote = _optional(note);
      tx.append((id, now) {
        createdId = id;
        return PlanSavedAdjusted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: goalId,
          deltaCents: deltaCents,
          note: cleanNote,
          source: source,
          trigger: trigger,
          occurredOn: occurredOn,
          ledgerTxnId: ledgerTxnId,
        );
      });
    });
    return createdId;
  }

  /// 目标创建时的期初留存：一条来源为「期初留存」的明细，而不是语义上的数字。
  Future<String> recordOpening({
    required String goalId,
    required int amountCents,
    required DateTime occurredOn,
  }) => record(
    goalId: goalId,
    deltaCents: amountCents,
    occurredOn: occurredOn,
    source: const PlanSavingSource.opening(),
    trigger: PlanSavingTrigger.opening,
  );


  /// 一个支出计划当前还能被攒钱占用的预算：自己负责且按平摊投影的部分。
  ///
  /// 逐日安排的预算（明细、按天投影）不能整笔调出，返回 0。
  int consumableBudgetCents(String nodeId) {
    final view = session.planBudgetView;
    final node = view.byId(nodeId);
    if (node == null) return 0;
    return savingBudgetConsumableCents(view, node);
  }

  /// 攒一笔：从某个支出计划的预算里调出一部分到攒钱计划。
  ///
  /// 来源计划的总额与「自己负责」额度同时减少这笔金额，攒钱计划记一条来源为
  /// 该预算的存入明细；两个决定各占一次提交，调用前已把条件全部核对完。
  Future<String> depositFromBudget({
    required String goalId,
    required String sourceNodeId,
    required int amountCents,
    DateTime? occurredOn,
    String? note,
    PlanSavingTrigger trigger = PlanSavingTrigger.manual,
  }) async {
    if (amountCents <= 0) throw ArgumentError('攒钱金额必须大于 0');
    final view = session.planBudgetView;
    final goal = view.byId(goalId);
    if (goal == null) throw ArgumentError('攒钱计划不存在');
    if (goal.direction != PlanBudgetDirection.inflow ||
        session.planSemantics.of(goalId)?.usage != PlanUsage.goal) {
      throw ArgumentError('只有攒钱计划可以攒一笔');
    }
    final source = view.byId(sourceNodeId);
    if (source == null) throw ArgumentError('来源计划不存在');
    if (source.id == goalId) throw ArgumentError('不能从攒钱计划自己占用');
    if (source.direction != PlanBudgetDirection.outflow) {
      throw ArgumentError('只能从支出计划的预算里攒一笔');
    }
    final consumable = savingBudgetConsumableCents(view, source);
    if (amountCents > consumable) {
      throw ArgumentError(
        '「${source.title}」还能占用的预算只有 ¥ ${Money(consumable)}',
      );
    }
    final own = view.ownAmountAt(source.id);
    await PlanBudgetUseCase(session: session).revise(
      RevisePlanBudget(
        nodeId: source.id,
        title: source.title,
        amountCents: source.amountCents - amountCents,
        ownAmountCents: own - amountCents,
        period: source.period,
        projection: source.projection,
        effectiveOn: planBudgetDay(session.now),
      ),
    );
    return record(
      goalId: goalId,
      deltaCents: amountCents,
      occurredOn: occurredOn ?? session.now,
      source: PlanSavingSource(
        PlanSavingSourceKind.budget,
        refId: source.id,
      ),
      note: note,
      trigger: trigger,
    );
  }

  /// 自动攒到期的月份：开启「每月自动攒」的攒钱计划，把从开始月到今天的每个
  /// 月份各记一笔存入，金额从配置的来源预算里占用；来源预算不够时按能占用的
  /// 部分记入。已经自动攒过的月份不会重复。返回新增明细的笔数。
  Future<int> autoSaveDue({required String goalId}) async {
    final node = session.planBudgetView.byId(goalId);
    if (node == null) return 0;
    final policy = session.planSemantics.of(goalId);
    if (policy == null ||
        policy.usage != PlanUsage.goal ||
        !policy.savingAuto) {
      return 0;
    }
    final monthly = policy.periodicSaveCents ?? 0;
    if (monthly <= 0) return 0;
    final today = planBudgetDay(session.now);
    final start = planBudgetDay(node.period.start);
    final end = node.period.end == null
        ? today
        : planBudgetDay(node.period.end!);
    if (start.isAfter(today)) return 0;
    final recorded = <String>{
      for (final record in session.planSavingLedger.recordsOf(goalId))
        if (record.trigger == PlanSavingTrigger.auto)
          _monthKey(record.occurredOn),
    };
    var created = 0;
    for (var index = 0; index < 600; index++) {
      final day = _addMonths(start, index);
      if (day.isAfter(today) || day.isAfter(end)) break;
      if (!recorded.add(_monthKey(day))) continue;
      created += await _autoDeposit(
        goalId: goalId,
        policy: policy,
        monthly: monthly,
        occurredOn: day,
      );
    }
    return created;
  }

  Future<int> _autoDeposit({
    required String goalId,
    required PlanSemantics policy,
    required int monthly,
    required DateTime occurredOn,
  }) async {
    final sources = policy.savingSourceBudgets;
    if (sources.isEmpty) {
      await record(
        goalId: goalId,
        deltaCents: monthly,
        occurredOn: occurredOn,
        source: const PlanSavingSource.freeFunds(),
        trigger: PlanSavingTrigger.auto,
        note: '每月自动攒',
      );
      return 1;
    }
    var remaining = monthly;
    var created = 0;
    for (final entry in sources.entries) {
      if (remaining <= 0) break;
      final available = consumableBudgetCents(entry.key);
      if (available <= 0) continue;
      final wanted = entry.value < remaining ? entry.value : remaining;
      final take = wanted < available ? wanted : available;
      if (take <= 0) continue;
      await depositFromBudget(
        goalId: goalId,
        sourceNodeId: entry.key,
        amountCents: take,
        occurredOn: occurredOn,
        note: '每月自动攒',
        trigger: PlanSavingTrigger.auto,
      );
      remaining -= take;
      created += 1;
    }
    if (created == 0) return 0;
    return created;
  }

  String _monthKey(DateTime day) => '${day.year}-${day.month}';

  DateTime _addMonths(DateTime start, int months) {
    final total = start.month - 1 + months;
    final year = start.year + total ~/ 12;
    final month = total % 12 + 1;
    final last = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, start.day > last ? last : start.day);
  }

  void _validateSource(PlanSavingSource source) {
    switch (source.kind) {
      case PlanSavingSourceKind.budget:
        final ref = source.refId;
        if (ref == null || session.planBudgetView.byId(ref) == null) {
          throw ArgumentError('来源预算不存在');
        }
      case PlanSavingSourceKind.account:
        final ref = source.refId;
        if (ref == null ||
            !session.view.accounts.any(
              (account) => account.id == ref && !account.deleted,
            )) {
          throw ArgumentError('来源账户不存在');
        }
      case PlanSavingSourceKind.incomeOccurrence:
        if (source.refId == null) throw ArgumentError('来源收入期次不能为空');
      case PlanSavingSourceKind.freeFunds:
      case PlanSavingSourceKind.opening:
      case PlanSavingSourceKind.unspecified:
        break;
    }
  }

  String? _optional(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}

/// 一个支出计划当前能被攒钱占用的预算：方向为支出、自己负责的那部分且按平摊
/// 投影。逐日安排的预算（明细、按天投影）不能整笔调出，返回 0。
int savingBudgetConsumableCents(PlanBudgetView view, PlanBudgetNode node) {
  if (node.direction != PlanBudgetDirection.outflow) return 0;
  if (_resolvedProjection(view, node) is! PlanBudgetStraightLineProjection) {
    return 0;
  }
  final own = view.ownAmountAt(node.id);
  return own > 0 ? own : 0;
}

PlanBudgetProjection? _resolvedProjection(
  PlanBudgetView view,
  PlanBudgetNode node,
) {
  PlanBudgetNode? current = node;
  var guard = 0;
  while (current != null && guard++ < 64) {
    final projection = current.projection;
    if (projection != null) return projection;
    current = current.parentId == null ? null : view.byId(current.parentId!);
  }
  return null;
}
