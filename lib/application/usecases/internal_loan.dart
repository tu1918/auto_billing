import 'dart:math' as math;

import '../../domain/derive_internal_loan.dart';
import '../../domain/derive_plan_budget.dart';
import '../../domain/model/internal_loan.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../session/ledger_session.dart';
import 'plan_budget.dart';

/// 预算容量借用。账户余额永远不会因为借贷关系本身而移动。
final class InternalLoanUseCase {
  const InternalLoanUseCase({required this.session});

  final LedgerSession session;

  Future<String> lend(LendBudgetCapacity command) async {
    final issuedOn = _dayNotPast(command.issuedOn);
    final repayBy = _day(command.repayBy);
    if (command.amountCents <= 0) throw ArgumentError('借用额度必须大于 0');
    if (repayBy.isBefore(issuedOn)) {
      throw ArgumentError('归还日期不能早于借出日期');
    }
    if (command.lenderNodeId == command.borrowerNodeId) {
      throw ArgumentError('不能把额度借给同一个计划');
    }

    var id = '';
    await session.run((tx) async {
      final view = derivePlanBudgetView(tx.evidence);
      final lender = view.byId(command.lenderNodeId);
      final borrower = view.byId(command.borrowerNodeId);
      if (lender == null || borrower == null) {
        throw ArgumentError('借出或借入计划不存在');
      }
      if (lender.direction != borrower.direction) {
        throw ArgumentError('只能在同一方向的计划之间借用额度');
      }
      if (lender.parentId == null || lender.parentId != borrower.parentId) {
        throw ArgumentError('内部借用只允许发生在同一父节点的直接子项之间');
      }

      final lenderOwn = view.ownAmountAt(lender.id);
      final lenderAvailable = view.availableAt(lender.id);
      if (command.amountCents > lenderOwn + lenderAvailable) {
        throw ArgumentError('借出额度超过可以暂时让出的计划容量');
      }
      final ownReduction = math.max(0, command.amountCents - lenderAvailable);
      final borrowerOwn = view.ownAmountAt(borrower.id);

      // 同一个事务先调整直接兄弟的额度，再记录必须归还的关系。
      PlanBudgetUseCase(session: session).rebalanceWithin(
        tx,
        RebalancePlanBudget(
          parentId: lender.parentId!,
          effectiveOn: issuedOn,
          children: [
            PlanBudgetAllocationChange(
              childId: lender.id,
              amountCents: lender.amountCents - command.amountCents,
              ownAmountCents: lenderOwn - ownReduction,
            ),
            PlanBudgetAllocationChange(
              childId: borrower.id,
              amountCents: borrower.amountCents + command.amountCents,
              ownAmountCents: borrowerOwn + command.amountCents,
            ),
          ],
        ),
      );
      tx.append((opId, now) {
        id = opId;
        return InternalLoanOpened(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          loan: InternalLoan(
            id: opId,
            lenderNodeId: lender.id,
            borrowerNodeId: borrower.id,
            principalCents: command.amountCents,
            issuedOn: issuedOn,
            repayBy: repayBy,
          ),
        );
      });
    });
    return id;
  }

  Future<void> repay(RepayBorrowedCapacity command) async {
    final repaidOn = _dayNotPast(command.repaidOn);
    if (command.amountCents <= 0) throw ArgumentError('归还额度必须大于 0');
    await session.run((tx) async {
      final loans = deriveInternalLoanView(tx.evidence);
      final loan = loans.byId(command.loanId);
      if (loan == null) throw ArgumentError('内部借用不存在');
      if (command.amountCents > loans.outstandingOf(loan.id)) {
        throw ArgumentError('归还额度超过尚未归还的余额');
      }
      final view = derivePlanBudgetView(tx.evidence);
      final borrower = view.byId(loan.borrowerNodeId);
      final lender = view.byId(loan.lenderNodeId);
      if (borrower == null || lender == null) {
        throw ArgumentError('借款计划的节点不存在');
      }
      if (borrower.parentId == null || borrower.parentId != lender.parentId) {
        throw ArgumentError('借款计划已经不在同一父节点下，无法自动归还预算容量');
      }
      final borrowerOwn = view.ownAmountAt(borrower.id);
      final borrowerAvailable = view.availableAt(borrower.id);
      if (command.amountCents > borrowerOwn + borrowerAvailable) {
        throw ArgumentError('借入计划当前没有足够的计划容量可以归还');
      }
      final ownReduction = math.max(0, command.amountCents - borrowerAvailable);
      final lenderOwn = view.ownAmountAt(lender.id);
      PlanBudgetUseCase(session: session).rebalanceWithin(
        tx,
        RebalancePlanBudget(
          parentId: borrower.parentId!,
          effectiveOn: repaidOn,
          children: [
            PlanBudgetAllocationChange(
              childId: borrower.id,
              amountCents: borrower.amountCents - command.amountCents,
              ownAmountCents: borrowerOwn - ownReduction,
            ),
            PlanBudgetAllocationChange(
              childId: lender.id,
              amountCents: lender.amountCents + command.amountCents,
              ownAmountCents: lenderOwn + command.amountCents,
            ),
          ],
        ),
      );
      tx.append(
        (opId, now) => InternalLoanRepaid(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          loanId: loan.id,
          amountCents: command.amountCents,
          repaidOn: repaidOn,
        ),
      );
    });
  }

  /// 免除归还只关闭剩余债权，不会把额度自动还给借出计划。
  Future<void> forgive(ForgiveInternalLoan command) async {
    final forgivenOn = _dayNotPast(command.forgivenOn);
    final reason = command.reason.trim();
    if (reason.isEmpty) throw ArgumentError('免除归还需要说明原因');
    if (command.amountCents <= 0) throw ArgumentError('免除额度必须大于 0');
    await session.run((tx) async {
      final loans = deriveInternalLoanView(tx.evidence);
      final loan = loans.byId(command.loanId);
      if (loan == null) throw ArgumentError('内部借用不存在');
      if (command.amountCents > loans.outstandingOf(loan.id)) {
        throw ArgumentError('免除额度超过尚未归还的余额');
      }
      tx.append(
        (opId, now) => InternalLoanForgiven(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          loanId: loan.id,
          amountCents: command.amountCents,
          forgivenOn: forgivenOn,
          reason: reason,
        ),
      );
    });
  }

  DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

  DateTime _dayNotPast(DateTime value) {
    final day = _day(value);
    if (day.isBefore(_day(session.now))) {
      throw ArgumentError('生效日期不能早于今天');
    }
    return day;
  }
}
