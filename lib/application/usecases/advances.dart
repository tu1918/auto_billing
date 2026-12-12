import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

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
    return borrowId;
  }

  Future<String> markReimbursable({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
    bool settleToOrigin = true,
  }) async {
    final txn = session.view.txns.where((item) => item.id == txnId).firstOrNull;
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
    final txn = session.view.txns.where((item) => item.id == txnId).firstOrNull;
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
    return created;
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
      final txn = session.view.txns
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
  }

  /// 结束垫付：剩下的不再等收回，未收回部分按原支出计为个人消费。
  /// 不新增流水，也不改账户余额。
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
  }
}
