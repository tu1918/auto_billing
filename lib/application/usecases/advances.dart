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

  Future<String> markReimbursable({
    required String txnId,
    required String externalParty,
    DateTime? dueAt,
    String? reason,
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
    final due = dueAt ?? session.now.add(const Duration(days: 30));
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
        );
      });
    });
    return created;
  }

  /// 记录一笔收回。`txnId` 为空时由派生层补一条「收回」流水。
  Future<void> settle({
    required String borrowId,
    required int amountCents,
    String? txnId,
  }) async {
    final borrow = _require(borrowId);
    if (borrow.toAccountId != null) {
      throw ArgumentError('内部垫付请用补回资金转移结清');
    }
    if (borrow.isSettled) throw ArgumentError('这笔垫付已经结清');
    if (amountCents <= 0) throw ArgumentError('结算金额需要大于 0');
    if (amountCents > borrow.outstandingCents) {
      throw ArgumentError('结算金额不能超过未结金额');
    }

    final linked = txnId?.trim();
    if (linked != null && linked.isNotEmpty) {
      final txn = session.view.txns
          .where((item) => item.id == linked)
          .firstOrNull;
      if (txn == null) throw ArgumentError('关联流水不存在');
      if (txn.direction != Direction.inflow) {
        throw ArgumentError('只能关联入账流水');
      }
      if (txn.amountCents != amountCents) {
        throw ArgumentError('关联流水金额与结算金额不一致');
      }
      if (txn.advanceId != null) {
        throw ArgumentError('这笔流水已经关联到其他垫付');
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
    if (borrow.toAccountId != null) {
      throw ArgumentError('内部垫付请用资金转移补回，不能按个人支出结束');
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
              borrow.toAccountId == null &&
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
