import '../../core/money.dart';
import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_saving.dart';
import '../../domain/derive_plan_semantics.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../domain/model/ledger_view.dart';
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

  /// 攒一笔：生成一笔不计入收支、不动账户余额的调拨流水，并记入攒钱计划。
  ///
  /// 来源可以是自由资金，也可以是某个支出计划的预算（[sourceNodeId] 非空时
  /// 同时从来源预算里让出额度）。开了账户追踪时 [accountId] 记录这笔钱来自
  /// 哪个账户；流水只是归属记录，不动账户余额。
  Future<String> deposit({
    required String goalId,
    required int amountCents,
    DateTime? occurredOn,
    String? sourceNodeId,
    String? accountId,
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
    if (sourceNodeId != null) {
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
    }
    final accountHint = _accountHintOf(accountId);
    final source = sourceNodeId == null
        ? const PlanSavingSource.freeFunds()
        : PlanSavingSource(PlanSavingSourceKind.budget, refId: sourceNodeId);
    return _recordWithTransfer(
      goalId: goalId,
      goalTitle: goal.title,
      deltaCents: amountCents,
      occurredOn: occurredOn ?? session.now,
      source: source,
      trigger: trigger,
      note: note,
      accountHint: accountHint,
    );
  }

  /// 从某个支出计划的预算里攒一笔。保留旧入口：来源预算与存入一起记。
  Future<String> depositFromBudget({
    required String goalId,
    required String sourceNodeId,
    required int amountCents,
    DateTime? occurredOn,
    String? note,
    PlanSavingTrigger trigger = PlanSavingTrigger.manual,
    String? accountId,
  }) => deposit(
    goalId: goalId,
    amountCents: amountCents,
    occurredOn: occurredOn,
    sourceNodeId: sourceNodeId,
    accountId: accountId,
    note: note,
    trigger: trigger,
  );

  /// 关联已有流水：一笔收入或资金转移流水直接算作攒入。
  Future<String> linkExistingTxn({
    required String goalId,
    required String txnId,
  }) async {
    final goal = session.planBudgetView.byId(goalId);
    if (goal == null) throw ArgumentError('攒钱计划不存在');
    if (session.planSemantics.of(goalId)?.usage != PlanUsage.goal) {
      throw ArgumentError('只有攒钱计划可以记入流水');
    }
    final txn = session.view.txnsOf()
        .where((item) => item.id == txnId)
        .firstOrNull;
    if (txn == null) throw ArgumentError('流水不存在');
    if (txn.flow != FlowKind.income && txn.flow != FlowKind.transfer) {
      throw ArgumentError('只能把收入或资金转移流水记入攒钱计划');
    }
    if (session.planSavingLedger
        .recordsOf(goalId)
        .any((record) => record.ledgerTxnId == txn.id)) {
      throw ArgumentError('这笔流水已经在这个攒钱计划里');
    }
    final source = txn.flow == FlowKind.income
        ? PlanSavingSource(PlanSavingSourceKind.incomeOccurrence, refId: txn.id)
        : txn.accountId == null
        ? const PlanSavingSource.freeFunds()
        : PlanSavingSource(PlanSavingSourceKind.account, refId: txn.accountId);
    late String createdId;
    await session.run((tx) async {
      tx.append((id, now) {
        createdId = id;
        return PlanSavedAdjusted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: goalId,
          deltaCents: txn.amountCents,
          source: source,
          trigger: PlanSavingTrigger.manual,
          occurredOn: txn.occurredAt,
          ledgerTxnId: txn.id,
        );
      });
    });
    return createdId;
  }

  /// 开了账户追踪时，调拨流水要具体到来源账户；没开则只记自由资金。
  String? _accountHintOf(String? accountId) {
    if (accountId == null) return null;
    if (!session.config.accountTrackingEnabled) return null;
    for (final account in session.view.accounts) {
      if (account.id == accountId && !account.deleted) {
        return account.displayName;
      }
    }
    throw ArgumentError('来源账户不存在');
  }

  /// 写一条调拨流水（不计入收支、不动余额），再记一条带流水引用的存入明细。
  Future<String> _recordWithTransfer({
    required String goalId,
    required String goalTitle,
    required int deltaCents,
    required DateTime occurredOn,
    required PlanSavingSource source,
    required PlanSavingTrigger trigger,
    String? note,
    String? accountHint,
  }) async {
    final cleanNote = _optional(note);
    late String createdId;
    await session.run((tx) async {
      late String txnId;
      tx.append((id, now) {
        txnId = 'manual:$id';
        return TxnAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountHint: accountHint,
          occurredAt: occurredOn,
          amountCents: deltaCents,
          direction: Direction.outflow,
          flow: FlowKind.transfer,
          counterparty: '',
          description: '攒钱计划 · $goalTitle',
          affectsBalance: false,
        );
      });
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
          ledgerTxnId: txnId,
        );
      });
    });
    return createdId;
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
    final accountId = _autoAccountId(policy);
    final sources = policy.savingSourceBudgets;
    if (sources.isEmpty) {
      await deposit(
        goalId: goalId,
        amountCents: monthly,
        occurredOn: occurredOn,
        accountId: accountId,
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
      await deposit(
        goalId: goalId,
        sourceNodeId: entry.key,
        amountCents: take,
        occurredOn: occurredOn,
        accountId: accountId,
        note: '每月自动攒',
        trigger: PlanSavingTrigger.auto,
      );
      remaining -= take;
      created += 1;
    }
    if (created == 0) return 0;
    return created;
  }

  /// 自动攒沿用攒钱计划上选的预计落点账户；没开账户追踪或账户已删就只记自由资金。
  String? _autoAccountId(PlanSemantics policy) {
    if (!session.config.accountTrackingEnabled) return null;
    final id = policy.preferredAccountId;
    if (id == null) return null;
    return session.view.accounts.any(
          (account) => account.id == id && !account.deleted,
        )
        ? id
        : null;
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
