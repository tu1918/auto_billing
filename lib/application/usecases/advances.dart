import '../../domain/model/category.dart';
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

  Future<void> markClaimed(String borrowId) async {
    final borrow = _require(borrowId);
    if (borrow.advanceKind != AdvanceKind.reimbursement) {
      throw ArgumentError('只有报销垫付需要标记待报销');
    }
    if (borrow.isSettled) throw ArgumentError('这笔垫付已经结清');
    if (borrow.claimStatus == AdvanceClaimStatus.pending) return;
    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowClaimed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
        ),
      );
    });
  }

  /// 记录一笔结算。`txnId` 为空时由派生层补一条「报销到账」流水。
  Future<void> settle({
    required String borrowId,
    required int amountCents,
    String? txnId,
  }) async {
    final borrow = _require(borrowId);
    if (borrow.advanceKind != AdvanceKind.reimbursement) {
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

  /// 核销未结部分：不改余额，只在核销月份计一笔支出。
  Future<void> writeOff({
    required String borrowId,
    required int amountCents,
    String? categoryId,
  }) async {
    final borrow = _require(borrowId);
    if (borrow.toAccountId != null) {
      throw ArgumentError('内部垫付请用资金转移补回，不能核销为支出');
    }
    if (borrow.isSettled) throw ArgumentError('这笔垫付已经结清');
    if (amountCents <= 0) throw ArgumentError('核销金额需要大于 0');
    if (amountCents > borrow.outstandingCents) {
      throw ArgumentError('核销金额不能超过未结金额');
    }
    final category = categoryId?.trim();
    if (category != null && category.isNotEmpty) {
      final node = session.view.categories.byId(category);
      if (node == null || session.view.categories.isArchived(category)) {
        throw ArgumentError('类目不存在或已停用');
      }
      if (node.kind != CategoryKind.expense) {
        throw ArgumentError('核销垫付只能选支出类目');
      }
    }

    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowWrittenOff(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
          amountCents: amountCents,
          categoryId: category == null || category.isEmpty ? null : category,
          occurredAt: now,
        ),
      );
    });
  }

  Future<void> cancel(String borrowId) async {
    final borrow = _require(borrowId);
    if (borrow.cancelled) return;
    if (borrow.repaidCents > 0 || borrow.writtenOffCents > 0) {
      throw ArgumentError('已经有结算或核销，不能取消');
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
