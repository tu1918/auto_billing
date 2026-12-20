import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/party.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../session/ledger_session.dart';
import 'parties.dart';
import 'plan_budget.dart';
import 'plan_funding.dart';
import 'plan_semantics.dart';

/// 垫付 / 应收：外部报销与内部需补回共用生命周期。
/// 可报销不能由机器判断，标记动作只从这里进入。
final class AdvanceUseCase {
  const AdvanceUseCase({required this.session});

  final LedgerSession session;

  Borrow? _find(String borrowId) =>
      session.view.borrows.where((borrow) => borrow.id == borrowId).firstOrNull;

  Borrow _require(String borrowId) {
    final borrow = _find(borrowId);
    if (borrow == null) throw ArgumentError('垫付记录不存在');
    return borrow;
  }

  /// 手动记一笔对外待收：钱借给别人 / 替别人垫付，等对方还。
  /// [accountId] 不为空时同时补一笔「不计入」的出账流水，让账户余额跟着变；
  /// 为空则只记欠条，不动余额。
  Future<String> createReceivable({
    required String externalParty,
    required int amountCents,
    DateTime? borrowedAt,
    DateTime? dueAt,
    String reason = '',
    String? accountId,
    bool settleToOrigin = true,
  }) => _create(
    advanceKind: AdvanceKind.loan,
    externalParty: externalParty,
    amountCents: amountCents,
    borrowedAt: borrowedAt,
    dueAt: dueAt,
    reason: reason,
    accountId: accountId,
    settleToOrigin: settleToOrigin,
  );

  /// 手动记一笔对外待还：别人借给我，等我还给对方。
  /// [accountId] 不为空表示钱已经到账，会补一笔「不计入」的入账流水。
  Future<String> createPayable({
    required String externalParty,
    required int amountCents,
    DateTime? borrowedAt,
    DateTime? dueAt,
    String reason = '',
    String? accountId,
    bool settleToOrigin = true,
  }) => _create(
    advanceKind: AdvanceKind.debt,
    externalParty: externalParty,
    amountCents: amountCents,
    borrowedAt: borrowedAt,
    dueAt: dueAt,
    reason: reason,
    accountId: accountId,
    settleToOrigin: settleToOrigin,
  );

  Future<String> _create({
    required AdvanceKind advanceKind,
    required String externalParty,
    required int amountCents,
    required DateTime? borrowedAt,
    required DateTime? dueAt,
    required String reason,
    required String? accountId,
    required bool settleToOrigin,
  }) async {
    final party = externalParty.trim();
    if (party.isEmpty) throw ArgumentError('请填写往来对象');
    if (amountCents <= 0) throw ArgumentError('金额需要大于 0');

    final account = accountId?.trim();
    final hasAccount = account != null && account.isNotEmpty;
    final existing = hasAccount
        ? session.view.accounts.where((item) => item.id == account).firstOrNull
        : null;
    if (hasAccount && existing == null) throw ArgumentError('账户不存在');

    final payable = advanceKind == AdvanceKind.debt;
    final now = session.now;
    final picked = borrowedAt;
    // 对话框只选日期。选今天时保留当前时刻，避免落在账户校准之前被
    // 期初余额吸收；过去 / 未来的日期统一放中午，避开零点边界。
    var occurredAt = picked == null
        ? now
        : (picked.year == now.year &&
                  picked.month == now.month &&
                  picked.day == now.day
              ? now
              : DateTime(picked.year, picked.month, picked.day, 12));
    final anchor = existing?.openingBalanceAt;
    if (anchor != null && !occurredAt.isAfter(anchor)) {
      occurredAt = anchor.add(const Duration(seconds: 1));
    }
    final reasonText = reason.trim();
    String? manualId;
    var borrowId = '';

    await session.run((tx) async {
      if (hasAccount) {
        tx.append((id, now) {
          manualId = id;
          return TxnAdded(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            accountHint: existing!.id.replaceFirst('acct:', ''),
            occurredAt: occurredAt,
            amountCents: amountCents,
            direction: payable ? Direction.inflow : Direction.outflow,
            // 先按支出 / 收入落账，再由往来标记把本金排除出个人收支。
            flow: payable ? FlowKind.income : FlowKind.expense,
            counterparty: party,
            description: reasonText.isEmpty
                ? (payable ? '借入' : '借出')
                : reasonText,
          );
        });
      }
      tx.append((id, now) {
        borrowId = id;
        return Borrowed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: payable ? null : account,
          toAccountId: payable ? account : null,
          amountCents: amountCents,
          borrowedAt: occurredAt,
          dueAt: dueAt,
          reason: reasonText.isEmpty ? (payable ? '借入' : '借出') : reasonText,
          advanceKind: advanceKind,
          originTxnId: manualId == null ? null : 'manual:$manualId',
          externalParty: party,
          settleToOrigin: settleToOrigin,
        );
      });
    });
    final originTxnId = manualId == null ? null : 'manual:$manualId';
    if (originTxnId != null) {
      await _createCompanion(
        sourceTxnId: originTxnId,
        receivable: !payable,
        amountCents: amountCents,
        party: party,
        expectedOn: dueAt ?? occurredAt,
      );
    }
    return borrowId;
  }

  Future<String> markReimbursable({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
    bool settleToOrigin = true,
  }) async {
    final txn = session.view.txnsOf().where((item) => item.id == txnId).firstOrNull;
    if (txn == null) throw ArgumentError('流水不存在');
    if (!txn.isEffective || txn.direction != Direction.outflow) {
      throw ArgumentError('只有有效的出账流水可以标记为可报销');
    }
    if (txn.flow != FlowKind.expense) {
      throw ArgumentError('资金转移、理财与不计入流水不能标记为可报销');
    }
    if (txn.advanceId != null) throw ArgumentError('这笔流水已经是垫付');
    final party = externalParty.trim();
    if (party.isEmpty) throw ArgumentError('请填写报销对象');
    final due = dueAt;
    final reasonText = reason?.trim() ?? '';

    var created = '';
    await session.run((tx) async {
      tx.append((opId, now) {
        created = opId;
        return Borrowed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: txn.accountId,
          toAccountId: null,
          amountCents: txn.amountCents,
          dueAt: due,
          reason: reasonText.isEmpty ? '报销垫付' : reasonText,
          advanceKind: AdvanceKind.reimbursement,
          originTxnId: txn.id,
          externalParty: party,
          claimStatus: AdvanceClaimStatus.none,
          settleToOrigin: settleToOrigin,
        );
      });
    });
    await _createCompanion(
      sourceTxnId: txn.id,
      receivable: true,
      amountCents: txn.amountCents,
      party: party,
      expectedOn: due ?? txn.occurredAt,
    );
    return created;
  }

  /// 把一笔已到账的收入标记为借入：保留账户余额，移出收入统计，
  /// 同时在「待还」里建一条同额欠款。
  Future<String> markPayable({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
    bool settleToOrigin = true,
  }) async {
    final txn = session.view.txnsOf().where((item) => item.id == txnId).firstOrNull;
    if (txn == null) throw ArgumentError('流水不存在');
    if (!txn.isEffective || txn.direction != Direction.inflow) {
      throw ArgumentError('只有有效的入账流水可以标记为待还');
    }
    if (txn.flow != FlowKind.income) {
      throw ArgumentError('资金转移、理财与不计入流水不能标记为待还');
    }
    if (txn.advanceId != null) throw ArgumentError('这笔流水已经是往来');
    final party = externalParty.trim();
    if (party.isEmpty) throw ArgumentError('请填写还款对象');
    final due = dueAt;
    final reasonText = reason?.trim() ?? '';

    var created = '';
    await session.run((tx) async {
      tx.append((opId, now) {
        created = opId;
        return Borrowed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: null,
          toAccountId: txn.accountId,
          amountCents: txn.amountCents,
          borrowedAt: txn.occurredAt,
          dueAt: due,
          reason: reasonText.isEmpty ? '借入' : reasonText,
          advanceKind: AdvanceKind.debt,
          originTxnId: txn.id,
          externalParty: party,
          settleToOrigin: settleToOrigin,
        );
      });
    });
    await _createCompanion(
      sourceTxnId: txn.id,
      receivable: false,
      amountCents: txn.amountCents,
      party: party,
      expectedOn: due ?? txn.occurredAt,
    );
    return created;
  }

  /// 伴生计划：由哪条真实流水标记而来。
  ///
  /// 计划层只记「预计有一笔外部流入 / 流出」，不挂欠条；两边各自记下自己来自
  /// 哪条流水，编排时按这条流水对上，不互相引用。
  String? _companionNodeOf(Borrow borrow) {
    final sourceTxnId = borrow.originTxnId;
    if (sourceTxnId == null || sourceTxnId.isEmpty) return null;
    for (final policy in session.planSemantics.all) {
      if (policy.usage == PlanUsage.due && policy.sourceTxnId == sourceTxnId) {
        return policy.nodeId;
      }
    }
    return null;
  }

  Future<void> _createCompanion({
    required String sourceTxnId,
    required bool receivable,
    required int amountCents,
    required String party,
    required DateTime expectedOn,
  }) async {
    final kind = receivable ? PartyKind.receivable : PartyKind.payable;
    final partyId =
        session.view.parties.byName(party, kind: kind)?.id ??
        await PartyUseCase(session: session).add(party, kind: kind);
    final day = planBudgetDay(expectedOn);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '${receivable ? '待收' : '待还'} · $party',
        direction: receivable
            ? PlanBudgetDirection.inflow
            : PlanBudgetDirection.outflow,
        amountCents: amountCents,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: amountCents)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        counterpartyId: partyId,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.due,
        sourceTxnId: sourceTxnId,
      ),
    );
  }

  /// 收回 / 还款时给伴生计划记结算。计划层与账户层各自记账，这里只做编排；
  /// 流水对不上时不动计划，留给用户手动结算。
  Future<void> _settleCompanion(
    Borrow borrow,
    int amountCents,
    String? txnId,
  ) async {
    final nodeId = _companionNodeOf(borrow);
    final linked = txnId?.trim();
    if (nodeId == null || linked == null || linked.isEmpty) return;
    final funding = PlanFundingUseCase(session: session);
    try {
      if (borrow.isPayable) {
        await funding.linkExistingExpense(
          nodeId: nodeId,
          txnId: linked,
          amountCents: amountCents,
        );
      } else {
        await funding.linkExistingIncome(
          nodeId: nodeId,
          txnId: linked,
          amountCents: amountCents,
        );
      }
    } on Object {
      // 计划层独立：流水方向或口径对不上时，不拦账户层的还款。
    }
  }

  Future<void> _closeCompanion(Borrow borrow) async {
    final nodeId = _companionNodeOf(borrow);
    if (nodeId == null) return;
    try {
      await PlanBudgetUseCase(session: session).seal(
        SealPlanBudget(nodeId: nodeId, effectiveOn: planBudgetDay(session.now)),
      );
    } on Object {
      // 计划已经封存或不存在时不必再拦账户层。
    }
  }

  /// 记录一笔收回或还款。`txnId` 为空时由派生层补一条资金腿。
  ///
  /// 账户间欠条（内部）必须关联一条真实流水才能补回：
  /// 入账的资金转移腿、落在欠条里待收回的那一侧、
  /// 金额不超过未结、没有挂别的往来。派生层给这条腿挂上
  /// advanceId，不改它的收支口径。
  Future<void> settle({
    required String borrowId,
    required int amountCents,
    String? txnId,
  }) async {
    final borrow = _require(borrowId);
    final linked = txnId?.trim();
    if (borrow.isInternal) {
      if (linked == null || linked.isEmpty) {
        throw ArgumentError('账户间欠条的补回必须关联一条真实流水');
      }
    }
    if (borrow.isSettled) throw ArgumentError('这笔往来已经结清');
    if (amountCents <= 0) throw ArgumentError('结算金额需要大于 0');
    if (amountCents > borrow.outstandingCents) {
      throw ArgumentError('结算金额不能超过未结金额');
    }

    if (linked != null && linked.isNotEmpty) {
      final txn = session.view.txnsOf()
          .where((item) => item.id == linked)
          .firstOrNull;
      if (txn == null) throw ArgumentError('关联流水不存在');
      final expected = borrow.isPayable ? Direction.outflow : Direction.inflow;
      if (txn.direction != expected) {
        throw ArgumentError(borrow.isPayable ? '还款只能关联出账流水' : '收回只能关联入账流水');
      }
      if (borrow.isInternal) {
        // 补回落在欠条里待收回的一侧：入账的资金转移腿。
        if (txn.flow != FlowKind.transfer) {
          throw ArgumentError('补回只能关联资金转移腿');
        }
        if (txn.accountId != borrow.fromAccountId) {
          throw ArgumentError('补回的账户要和欠条里待收回的一侧一致');
        }
      }
      if (txn.amountCents < amountCents) {
        throw ArgumentError('关联流水金额不能小于结算金额');
      }
      // 冲本金可以小于流水金额：月供里超出本金的部分是利息，
      // 由还款侧的本金口径在派生层拆出来，不再要求两者相等。
      if (txn.advanceId != null) {
        throw ArgumentError('这笔流水已经关联到其他往来');
      }
    }

    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowRepaid(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
          amountCents: amountCents,
          txnId: linked == null || linked.isEmpty ? null : linked,
          settledAt: now,
        ),
      );
    });
    await _settleCompanion(borrow, amountCents, linked);
  }

  /// 更新对外应收的预计损失。名义未结金额不改，预计可收回金额由它
  /// 减去预计损失派生。
  Future<void> estimateLoss({
    required String borrowId,
    required int estimatedLossCents,
  }) async {
    final borrow = _require(borrowId);
    if (!borrow.isExternalReceivable) {
      throw ArgumentError('只有对外应收可以设置预计损失');
    }
    if (estimatedLossCents < 0 ||
        estimatedLossCents > borrow.outstandingCents) {
      throw ArgumentError('预计损失必须在零和未收金额之间');
    }
    if (estimatedLossCents == borrow.estimatedLossCents) return;
    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowLossEstimated(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
          estimatedLossCents: estimatedLossCents,
        ),
      );
    });
  }

  /// 结束垫付：剩下的不再等收回，在结束月份确认损失。
  /// 不新增资金流水，也不改账户余额。
  Future<void> close(String borrowId) async {
    final borrow = _require(borrowId);
    if (borrow.isInternal) {
      throw ArgumentError('内部垫付请用资金转移补回，不能按个人支出结束');
    }
    if (borrow.isPayable) {
      throw ArgumentError('待还只能记还款结清，不能按个人支出结束');
    }
    if (borrow.isSettled || borrow.cancelled) return;
    final remaining = borrow.outstandingCents;
    if (remaining <= 0) return;
    if (borrow.repaidCents == 0) {
      await session.run((tx) async {
        tx.append(
          (opId, now) => BorrowCancelled(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            borrowId: borrowId,
          ),
        );
      });
      await _closeCompanion(borrow);
      return;
    }
    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowWrittenOff(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
          amountCents: remaining,
          categoryId: null,
          occurredAt: now,
        ),
      );
    });
    await _closeCompanion(borrow);
  }

  /// 批量按每笔未收金额记收回，只处理对外往来。
  Future<int> settleAll(Iterable<String> borrowIds) async {
    final targets = _externalPending(borrowIds);
    if (targets.isEmpty) return 0;
    await session.run((tx) async {
      for (final borrow in targets) {
        tx.append(
          (opId, now) => BorrowRepaid(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            borrowId: borrow.id,
            amountCents: borrow.outstandingCents,
            settledAt: now,
          ),
        );
      }
    });
    return targets.length;
  }

  /// 批量结束对外往来：没收回的直接撤销，部分收回的剩余转个人支出。
  Future<int> closeAll(Iterable<String> borrowIds) async {
    final targets = _externalPending(borrowIds);
    if (targets.isEmpty) return 0;
    await session.run((tx) async {
      for (final borrow in targets) {
        if (borrow.repaidCents == 0) {
          tx.append(
            (opId, now) => BorrowCancelled(
              id: opId,
              deviceId: tx.deviceId,
              recordedAt: now,
              borrowId: borrow.id,
            ),
          );
          continue;
        }
        tx.append(
          (opId, now) => BorrowWrittenOff(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            borrowId: borrow.id,
            amountCents: borrow.outstandingCents,
            categoryId: null,
            occurredAt: now,
          ),
        );
      }
    });
    return targets.length;
  }

  List<Borrow> _externalPending(Iterable<String> borrowIds) {
    final ids = borrowIds.toSet();
    return session.view.borrows
        .where(
          (borrow) =>
              ids.contains(borrow.id) &&
              borrow.isExternalReceivable &&
              !borrow.isSettled &&
              !borrow.cancelled &&
              borrow.outstandingCents > 0,
        )
        .toList();
  }

  Future<void> cancel(String borrowId) async {
    final borrow = _require(borrowId);
    if (borrow.cancelled) return;
    if (borrow.repaidCents > 0 || borrow.writtenOffCents > 0) {
      throw ArgumentError('已经有收回或结束记录，不能取消');
    }
    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowCancelled(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
        ),
      );
    });
    await _closeCompanion(borrow);
  }
}
