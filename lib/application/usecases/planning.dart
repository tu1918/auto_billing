import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/time_window.dart';
import '../session/ledger_session.dart';

final class PlanningUseCase {
  const PlanningUseCase({required this.session});

  final LedgerSession session;

  /// 建一条一次性计划。类型决定字段：
  /// 收支填单账户与类目；转移必填两个不同账户；归还必填欠条。
  /// [windowDays] 是可选的浮动天数：> 0 时计划时间是
  /// 首日到首日 + N 天的一个范围。
  Future<String> addFutureFlow({
    required PlanKind kind,
    required String title,
    required int amountCents,
    DateTime? expectedAt,
    DateTime? expectedFrom,
    DateTime? expectedTo,
    int windowDays = 0,
    String? categoryId,
    String? accountId,
    String? fromAccountId,
    String? toAccountId,
    String? advanceId,
    int? principalCents,
    String counterparty = '',
    TimingCertainty timingCertainty = TimingCertainty.likely,
    CommitmentKind commitment = CommitmentKind.discretionary,
    String? planId,
  }) async {
    final cleanTitle = _validateTitleAmount(title, amountCents);
    if (windowDays < 0) throw ArgumentError('浮动天数不能为负');
    _validateKind(
      kind: kind,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      advanceId: advanceId,
      principalCents: principalCents,
    );
    final category = _optional(categoryId);
    final account = _optional(accountId);
    final from = _optional(fromAccountId);
    final to = _optional(toAccountId);
    final advance = _optional(advanceId);
    final targetPlanId = _requireOpenPlan(planId);
    var window = _windowOf(expectedFrom, expectedTo);
    if (windowDays > 0) {
      if (window != null) throw ArgumentError('浮动天数与预期时间窗不能同时填');
      if (expectedAt == null) throw ArgumentError('浮动天数需要先有首日');
      final day = DateTime(expectedAt.year, expectedAt.month, expectedAt.day);
      window = TimeWindow(
        day,
        DateTime(day.year, day.month, day.day + windowDays + 1),
      );
    }
    if (window != null &&
        expectedAt != null &&
        (expectedAt.isBefore(window.from) || !expectedAt.isBefore(window.to))) {
      throw ArgumentError('计划日期必须落在预期时间窗内');
    }

    late String flowId;
    await session.run((tx) async {
      tx.append((id, now) {
        flowId = id;
        return FutureFlowAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: targetPlanId,
          spec: PlannedFlowSpec(
            id: id,
            kind: kind,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            timingCertainty: timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            fromAccountId: from,
            toAccountId: to,
            advanceId: advance,
            principalCents: principalCents,
            counterparty: counterparty.trim(),
            expectedAt: expectedAt,
            expectedWindow: window,
          ),
        );
      });
    });
    return flowId;
  }

  /// 用一条新版本替换一次性计划。旧记录留墓碑，新增与替换在同一个事务里；
  /// 这样详情页可以编辑名称、金额、日期、账户和类目，而不会丢掉原计划归属。
  Future<String> reviseFutureFlow({
    required String futureFlowId,
    required PlanKind kind,
    required String title,
    required int amountCents,
    DateTime? expectedAt,
    int windowDays = 0,
    String? categoryId,
    String? accountId,
    String? fromAccountId,
    String? toAccountId,
    String? advanceId,
    int? principalCents,
    CommitmentKind commitment = CommitmentKind.discretionary,
  }) async {
    final current = _requireFlow(futureFlowId);
    if (current.spec.sourceRuleId != null) {
      throw ArgumentError('周期期次请在整条周期计划里修改');
    }
    if (current.settledCents > 0 ||
        current.state == FutureFlowState.settled ||
        current.state == FutureFlowState.partiallySettled) {
      throw ArgumentError('已经结算或部分结算的计划记录不能修改');
    }
    final cleanTitle = _validateTitleAmount(title, amountCents);
    if (windowDays < 0) throw ArgumentError('浮动天数不能为负');
    _validateKind(
      kind: kind,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      advanceId: advanceId,
      principalCents: principalCents,
    );
    final category = _optional(categoryId);
    final account = _optional(accountId);
    final from = _optional(fromAccountId);
    final to = _optional(toAccountId);
    final advance = _optional(advanceId);
    final targetPlanId = _requireOpenPlan(current.planId);
    var expectedWindow = current.spec.expectedWindow;
    if (windowDays > 0) {
      if (expectedAt == null) throw ArgumentError('浮动天数需要先有首日');
      final day = DateTime(expectedAt.year, expectedAt.month, expectedAt.day);
      expectedWindow = TimeWindow(
        day,
        DateTime(day.year, day.month, day.day + windowDays + 1),
      );
    } else if (expectedAt != null) {
      expectedWindow = null;
    }

    late String revisedId;
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowDeleted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
      tx.append((id, now) {
        revisedId = id;
        return FutureFlowAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: targetPlanId,
          spec: PlannedFlowSpec(
            id: id,
            kind: kind,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            timingCertainty: current.spec.timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            fromAccountId: from,
            toAccountId: to,
            advanceId: advance,
            principalCents: principalCents,
            counterparty: current.spec.counterparty,
            expectedAt: expectedAt,
            expectedWindow: expectedWindow,
          ),
        );
      });
    });
    return revisedId;
  }

  Future<String> createRecurring({
    required PlanKind kind,
    required String title,
    required int amountCents,
    required DateTime firstDueAt,
    required RecurrenceSpec recurrence,
    DateTime? endDate,
    int windowDays = 0,
    String? categoryId,
    String? accountId,
    String? fromAccountId,
    String? toAccountId,
    String? advanceId,
    int? principalCents,
    String counterparty = '',
    bool autoDebit = false,
    TimingCertainty timingCertainty = TimingCertainty.fixed,
    CommitmentKind commitment = CommitmentKind.committed,
    String? sourceTxnId,
    String? planId,
  }) async {
    final cleanTitle = _validateTitleAmount(title, amountCents);
    if (windowDays < 0) throw ArgumentError('浮动天数不能为负');
    _validateKind(
      kind: kind,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      advanceId: advanceId,
      principalCents: principalCents,
    );
    _validateRecurrence(recurrence, firstDueAt: firstDueAt, endDate: endDate);
    final category = _optional(categoryId);
    final account = _optional(accountId);
    final from = _optional(fromAccountId);
    final to = _optional(toAccountId);
    final advance = _optional(advanceId);
    final targetPlanId = _requireOpenPlan(planId);

    late String ruleId;
    await session.run((tx) async {
      tx.append((id, now) {
        ruleId = id;
        return RecurringRuleCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: id,
          planId: targetPlanId,
          version: RecurringRuleVersion(
            effectiveFrom: firstDueAt,
            kind: kind,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            recurrence: recurrence,
            timingCertainty: timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            fromAccountId: from,
            toAccountId: to,
            advanceId: advance,
            principalCents: principalCents,
            counterparty: counterparty.trim(),
            autoDebit: autoDebit,
            endDate: endDate,
            windowDays: windowDays,
            sourceTxnId: sourceTxnId,
          ),
        );
      });
    });
    return ruleId;
  }

  Future<void> reviseRecurring({
    required String ruleId,
    required DateTime effectiveFrom,
    required PlanKind kind,
    required String title,
    required int amountCents,
    required RecurrenceSpec recurrence,
    DateTime? endDate,
    int windowDays = 0,
    String? categoryId,
    String? accountId,
    String? fromAccountId,
    String? toAccountId,
    String? advanceId,
    int? principalCents,
    String counterparty = '',
    bool autoDebit = false,
    TimingCertainty timingCertainty = TimingCertainty.fixed,
    CommitmentKind commitment = CommitmentKind.committed,
    String? sourceTxnId,
  }) async {
    if (session.planning.ruleById(ruleId) == null) {
      throw ArgumentError('周期规则不存在');
    }
    final cleanTitle = _validateTitleAmount(title, amountCents);
    if (windowDays < 0) throw ArgumentError('浮动天数不能为负');
    _validateKind(
      kind: kind,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      advanceId: advanceId,
      principalCents: principalCents,
    );
    _validateRecurrence(
      recurrence,
      firstDueAt: effectiveFrom,
      endDate: endDate,
    );
    final category = _optional(categoryId);
    final account = _optional(accountId);
    final from = _optional(fromAccountId);
    final to = _optional(toAccountId);
    final advance = _optional(advanceId);

    await session.run((tx) async {
      tx.append(
        (id, now) => RecurringRuleRevised(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          version: RecurringRuleVersion(
            effectiveFrom: effectiveFrom,
            kind: kind,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            recurrence: recurrence,
            timingCertainty: timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            fromAccountId: from,
            toAccountId: to,
            advanceId: advance,
            principalCents: principalCents,
            counterparty: counterparty.trim(),
            autoDebit: autoDebit,
            endDate: endDate,
            windowDays: windowDays,
            sourceTxnId: sourceTxnId,
          ),
        ),
      );
    });
  }

  Future<void> stopRecurring(
    String ruleId, {
    required DateTime effectiveFrom,
  }) async {
    if (session.planning.ruleById(ruleId) == null) {
      throw ArgumentError('周期规则不存在');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => RecurringRuleStopped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          effectiveFrom: effectiveFrom,
        ),
      );
    });
  }

  Future<void> skipFutureFlow(String futureFlowId) async {
    final flow = _requireFlow(futureFlowId);
    if (flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.cancelled ||
        flow.state == FutureFlowState.skipped) {
      throw ArgumentError('当前状态不能跳过');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSkipped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
    });
  }

  Future<void> undoSkipFutureFlow(String futureFlowId) async {
    final flow = _requireFlow(futureFlowId);
    if (flow.state != FutureFlowState.skipped) {
      throw ArgumentError('只有已跳过的计划收支可以撤销跳过');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSkipUndone(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
    });
  }

  Future<void> cancelFutureFlow(String futureFlowId) async {
    final flow = _requireFlow(futureFlowId);
    if (flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.cancelled ||
        flow.state == FutureFlowState.skipped) {
      throw ArgumentError('当前状态不能取消');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowCancelled(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
    });
  }

  /// 从规划里移除一条期次记录。这是计划层的墓碑，不删除或改写真实流水；
  /// 已经发生部分结算的期次必须保留结算证据，不能直接删掉。
  Future<void> deleteFutureFlow(String futureFlowId) async {
    final flow = _requireFlow(futureFlowId);
    if (flow.settledCents > 0 ||
        flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.partiallySettled) {
      throw ArgumentError('已经结算或部分结算的计划记录不能删除');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowDeleted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
    });
  }

  /// 删除整条周期计划：停止之后的生成，并移除当前视图里所有未发生结算的
  /// 期次。已结算、部分结算的期次保留，已经计入账本的流水也不会变化。
  Future<void> deleteRecurringRule(String ruleId) async {
    if (session.planning.ruleById(ruleId) == null) {
      throw ArgumentError('周期规则不存在');
    }
    final removable = [
      for (final flow in session.planning.flows)
        if (flow.spec.sourceRuleId == ruleId &&
            flow.settledCents == 0 &&
            flow.state != FutureFlowState.settled &&
            flow.state != FutureFlowState.partiallySettled)
          flow.spec.id,
    ];
    await session.run((tx) async {
      for (final flowId in removable) {
        tx.append(
          (id, now) => FutureFlowDeleted(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            futureFlowId: flowId,
          ),
        );
      }
      tx.append((id, now) {
        final today = DateTime(now.year, now.month, now.day);
        return RecurringRuleStopped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          effectiveFrom: today,
        );
      });
    });
  }

  Future<void> linkSettlement({
    required String futureFlowId,
    required String txnId,
    required int amountCents,
  }) async {
    if (amountCents <= 0) throw ArgumentError('关联金额必须大于 0');
    final flow = _requireFlow(futureFlowId);
    if (flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.skipped ||
        flow.state == FutureFlowState.cancelled ||
        flow.state == FutureFlowState.superseded) {
      throw ArgumentError('当前计划不能关联流水');
    }
    final txn = session.view.txnsOf().where((item) => item.id == txnId).firstOrNull;
    if (txn == null || !txn.isEffective) throw ArgumentError('真实流水不存在');
    final spec = flow.spec;
    switch (spec.kind) {
      case PlanKind.transfer:
        // 普通转移关联转出腿；挂欠条的分期补回关联转入腿，
        // 那是钱回到欠条待收回一侧的证据。组的两端都要与计划一致。
        final expectIn = spec.advanceId != null;
        if (txn.direction !=
            (expectIn ? Direction.inflow : Direction.outflow)) {
          throw ArgumentError(expectIn ? '关联流水必须是转入腿' : '关联流水必须是转出腿');
        }
        if (!expectIn && txn.accountId != spec.fromAccountId) {
          throw ArgumentError('转出腿要落在计划的转出账户上');
        }
        if (expectIn && txn.accountId != spec.toAccountId) {
          throw ArgumentError('补回腿要落在欠条待收回的账户上');
        }
        final group = session.view.groups
            .where((item) => item.txnIds.contains(txnId))
            .firstOrNull;
        if (group == null ||
            group.fromAccountId != spec.fromAccountId ||
            group.toAccountId != spec.toAccountId) {
          throw ArgumentError('转账流水与计划的两端不一致');
        }
      case PlanKind.expense || PlanKind.payable:
        if (txn.direction != Direction.outflow) {
          throw ArgumentError('真实流水方向与计划不一致');
        }
      case PlanKind.income || PlanKind.receivable:
        if (txn.direction != Direction.inflow) {
          throw ArgumentError('真实流水方向与计划不一致');
        }
    }
    if (spec.kind != PlanKind.transfer &&
        spec.accountId != null &&
        spec.accountId != txn.accountId) {
      throw ArgumentError('真实流水账户与计划不一致');
    }

    final links = _activeLinks();
    final duplicate = links.any(
      (link) => link.futureFlowId == futureFlowId && link.txnId == txnId,
    );
    if (duplicate) throw ArgumentError('已建立结算关联');
    final linkedToTxn = links
        .where((link) => link.txnId == txnId)
        .fold<int>(0, (sum, link) => sum + link.amountCents);
    if (linkedToTxn + amountCents > txn.amountCents) {
      throw ArgumentError('关联金额不能超过真实流水金额');
    }

    // 往来归还的关联是一次确认、两个 op：期次关联 + BorrowRepaid，
    // 金额取每期本金。只写计划 op 不动账本；欠条未结金额的变化
    // 来自账本 op。BorrowRepaid 没有撤销 op，必须整期关联，
    // 关联的流水不能再挂别的往来。
    String? repaymentBorrowId;
    var repaymentPrincipalCents = 0;
    if (spec.advanceId != null) {
      if (flow.settledCents != 0) {
        throw ArgumentError('往来归还必须整期关联，部分归还请在往来页记还款');
      }
      if (amountCents != spec.amount.expectedCents) {
        throw ArgumentError('往来归还必须整期关联');
      }
      final borrow = session.view.borrows
          .where((item) => item.id == spec.advanceId)
          .firstOrNull;
      if (borrow == null) throw ArgumentError('欠条不存在');
      if (borrow.cancelled) throw ArgumentError('欠条已取消');
      if (borrow.isSettled) throw ArgumentError('欠条已结清');
      if (txn.advanceId != null) {
        throw ArgumentError('这笔流水已经关联到其他往来');
      }
      repaymentBorrowId = borrow.id;
      repaymentPrincipalCents = spec.principalOf(spec.amount.expectedCents);
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSettlementLinked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
          txnId: txnId,
          amountCents: amountCents,
        ),
      );
      final borrowId = repaymentBorrowId;
      if (borrowId != null) {
        tx.append(
          (id, now) => BorrowRepaid(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            borrowId: borrowId,
            amountCents: repaymentPrincipalCents,
            txnId: txnId,
            settledAt: now,
          ),
        );
      }
    });
  }

  Future<void> unlinkSettlement({
    required String futureFlowId,
    required String txnId,
  }) async {
    final flow = _requireFlow(futureFlowId);
    // 往来归还的关联等于一次还款（写了 BorrowRepaid），没有撤销 op，
    // 不能解除；挂了欠条的转移补回同理。
    if (flow.spec.advanceId != null) {
      throw ArgumentError('挂了欠条的计划归还不能解除关联');
    }
    final active = _activeLinks().any(
      (link) => link.futureFlowId == futureFlowId && link.txnId == txnId,
    );
    if (!active) throw ArgumentError('结算关联不存在');
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSettlementUnlinked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
          txnId: txnId,
        ),
      );
    });
  }

  FutureFlow _requireFlow(String futureFlowId) {
    final flow = session.planning.flows
        .where((item) => item.spec.id == futureFlowId)
        .firstOrNull;
    if (flow == null) throw ArgumentError('未来流水不存在');
    return flow;
  }

  String _validateTitleAmount(String title, int amountCents) {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) throw ArgumentError('名称不能为空');
    if (amountCents <= 0) throw ArgumentError('金额必须大于 0');
    return cleanTitle;
  }

  /// 校验按类型：字段有没有意义、指向的东西存不存在、方向对不对。
  void _validateKind({
    required PlanKind kind,
    required int amountCents,
    required String? categoryId,
    required String? accountId,
    required String? fromAccountId,
    required String? toAccountId,
    required String? advanceId,
    required int? principalCents,
  }) {
    switch (kind) {
      case PlanKind.expense || PlanKind.income:
        if (fromAccountId != null || toAccountId != null) {
          throw ArgumentError('收支计划不使用双账户');
        }
        if (advanceId != null || principalCents != null) {
          throw ArgumentError('收支计划不挂欠条');
        }
        if (categoryId != null) {
          final node = session.view.categories.byId(categoryId);
          final expected = kind == PlanKind.income
              ? CategoryKind.income
              : CategoryKind.expense;
          if (node == null ||
              session.view.categories.isArchived(categoryId) ||
              node.kind != expected) {
            throw ArgumentError('类目不存在、已停用或方向不一致');
          }
        }
        _requireAccount(accountId);
      case PlanKind.transfer:
        if (categoryId != null) throw ArgumentError('资金转移不使用类目');
        if (accountId != null || principalCents != null) {
          throw ArgumentError('资金转移只填转出与转入账户');
        }
        if (fromAccountId == null || toAccountId == null) {
          throw ArgumentError('资金转移必须指定转出与转入账户');
        }
        if (fromAccountId == toAccountId) {
          throw ArgumentError('转出与转入账户不能相同');
        }
        _requireAccount(fromAccountId);
        _requireAccount(toAccountId);
        if (advanceId != null) {
          final borrow = _requireBorrow(advanceId);
          if (!borrow.isInternal) {
            throw ArgumentError('资金转移只能挂账户间欠条');
          }
        }
      case PlanKind.receivable || PlanKind.payable:
        if (categoryId != null) throw ArgumentError('归还计划不使用类目');
        _requireAccount(accountId);
        if (principalCents != null &&
            (principalCents <= 0 || principalCents > amountCents)) {
          throw ArgumentError('每期本金必须大于 0 且不超过期次金额');
        }
        final borrow = _requireBorrow(advanceId);
        if (kind == PlanKind.payable) {
          if (!borrow.isPayable) throw ArgumentError('应付归还必须挂应付欠条');
        } else if (!borrow.isExternalReceivable) {
          throw ArgumentError('应收归还必须挂对外欠条，账户间欠条用资金转移补回');
        }
    }
  }

  void _requireAccount(String? accountId) {
    if (accountId == null) return;
    if (!session.view.accounts.any(
      (item) => item.id == accountId && !item.deleted,
    )) {
      throw ArgumentError('账户不存在');
    }
  }

  Borrow _requireBorrow(String? advanceId) {
    if (advanceId == null || advanceId.isEmpty) {
      throw ArgumentError('归还计划必须挂欠条');
    }
    final borrow = session.view.borrows
        .where((item) => item.id == advanceId)
        .firstOrNull;
    if (borrow == null) throw ArgumentError('欠条不存在');
    if (borrow.cancelled) throw ArgumentError('欠条已取消');
    if (borrow.isSettled) throw ArgumentError('欠条已结清');
    return borrow;
  }

  void _validateRecurrence(
    RecurrenceSpec recurrence, {
    required DateTime firstDueAt,
    DateTime? endDate,
  }) {
    if (recurrence.interval <= 0) throw ArgumentError('周期必须大于 0');
    if (endDate != null && endDate.isBefore(firstDueAt)) {
      throw ArgumentError('重复结束日不能早于首次日期');
    }
  }

  TimeWindow? _windowOf(DateTime? from, DateTime? to) {
    if (from == null && to == null) return null;
    if (from == null || to == null || !from.isBefore(to)) {
      throw ArgumentError('预期时间窗无效');
    }
    return TimeWindow(from, to);
  }

  String? _requireOpenPlan(String? planId) {
    if (planId == null) return null;
    final plan = session.planning.planById(planId);
    if (plan == null) throw ArgumentError('计划不存在');
    if (plan.closed) throw ArgumentError('计划已结束');
    return planId;
  }

  String? _optional(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  List<FutureFlowSettlementLinked> _activeLinks() {
    final active = <String, FutureFlowSettlementLinked>{};
    for (final op in session.evidence.decisions) {
      switch (op) {
        case FutureFlowSettlementLinked link:
          active['${link.futureFlowId}|${link.txnId}'] = link;
        case FutureFlowSettlementUnlinked unlink:
          active.remove('${unlink.futureFlowId}|${unlink.txnId}');
        default:
          break;
      }
    }
    return List.unmodifiable(active.values);
  }
}
