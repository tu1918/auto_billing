import 'package:flowledger/application/usecases/internal_loan.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/internal_loan.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod _period() => PlanBudgetPeriod(
  start: DateTime(2026, 12, 15),
  end: DateTime(2026, 12, 20),
);

void main() {
  test('借用在同一事务里调整兄弟额度并留下归还关系', () async {
    final (session, _) = await planningSession();
    final plans = PlanBudgetUseCase(session: session);
    final parent = await plans.create(
      CreatePlanBudget(
        title: '父预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final lender = await plans.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '借出计划',
        direction: PlanBudgetDirection.outflow,
        amountCents: 4000,
        period: _period(),
      ),
    );
    final borrower = await plans.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '借入计划',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _period(),
      ),
    );

    final loans = InternalLoanUseCase(session: session);
    final loanId = await loans.lend(
      LendBudgetCapacity(
        lenderNodeId: lender.id,
        borrowerNodeId: borrower.id,
        amountCents: 3000,
        repayBy: DateTime(2026, 12, 20),
        issuedOn: DateTime(2026, 12, 15),
      ),
    );

    expect(session.planBudgetView.byId(lender.id)?.amountCents, 1000);
    expect(session.planBudgetView.ownAmountAt(lender.id), 1000);
    expect(session.planBudgetView.byId(borrower.id)?.amountCents, 5000);
    expect(session.planBudgetView.ownAmountAt(borrower.id), 5000);
    expect(session.planBudgetView.availableAt(parent.id), 4000);
    expect(session.internalLoans.outstandingOf(loanId), 3000);
    expect(
      session.evidence.decisions
          .whereType<PlanBudgetAllocationsRebalanced>()
          .where((op) => op.effectiveOn == DateTime(2026, 12, 15)),
      hasLength(1),
    );
    expect(
      session.evidence.decisions.whereType<InternalLoanOpened>(),
      hasLength(1),
    );
    expect(session.view.txnsOf(), isEmpty);
    expect(session.fundingAllocations, isEmpty);
  });

  test('归还会把额度转回，免除结束债权但不会自动还额度', () async {
    final (session, _) = await planningSession();
    final plans = PlanBudgetUseCase(session: session);
    final parent = await plans.create(
      CreatePlanBudget(
        title: '父预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final lender = await plans.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '借出计划',
        direction: PlanBudgetDirection.outflow,
        amountCents: 4000,
        period: _period(),
      ),
    );
    final borrower = await plans.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '借入计划',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _period(),
      ),
    );
    final loans = InternalLoanUseCase(session: session);
    final loanId = await loans.lend(
      LendBudgetCapacity(
        lenderNodeId: lender.id,
        borrowerNodeId: borrower.id,
        amountCents: 3000,
        repayBy: DateTime(2026, 12, 20),
        issuedOn: DateTime(2026, 12, 15),
      ),
    );

    await loans.repay(
      RepayBorrowedCapacity(
        loanId: loanId,
        amountCents: 2000,
        repaidOn: DateTime(2026, 12, 17),
      ),
    );
    expect(session.planBudgetView.byId(lender.id)?.amountCents, 3000);
    expect(session.planBudgetView.byId(borrower.id)?.amountCents, 3000);
    expect(session.internalLoans.outstandingOf(loanId), 1000);

    await loans.forgive(
      ForgiveInternalLoan(
        loanId: loanId,
        amountCents: 1000,
        forgivenOn: DateTime(2026, 12, 18),
        reason: '不再要求归还',
      ),
    );
    expect(session.internalLoans.outstandingOf(loanId), 0);
    expect(session.planBudgetView.byId(lender.id)?.amountCents, 3000);
    expect(session.planBudgetView.byId(borrower.id)?.amountCents, 3000);
    expect(
      session.internalLoans.isOverdue(loanId, DateTime(2026, 12, 21)),
      isFalse,
    );

    final opened = session.evidence.decisions
        .whereType<InternalLoanOpened>()
        .single;
    final repaid = session.evidence.decisions
        .whereType<InternalLoanRepaid>()
        .single;
    final forgiven = session.evidence.decisions
        .whereType<InternalLoanForgiven>()
        .single;
    expect(Op.fromJson(opened.toJson()).toJson(), opened.toJson());
    expect(Op.fromJson(repaid.toJson()).toJson(), repaid.toJson());
    expect(Op.fromJson(forgiven.toJson()).toJson(), forgiven.toJson());
  });

  test('非兄弟、跨方向和超过可让出容量时不会留下半成品', () async {
    final (session, _) = await planningSession();
    final plans = PlanBudgetUseCase(session: session);
    final parent = await plans.create(
      CreatePlanBudget(
        title: '父预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final lender = await plans.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '借出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 4000,
        period: _period(),
      ),
    );
    final income = await plans.create(
      CreatePlanBudget(
        title: '收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final other = await plans.create(
      CreatePlanBudget(
        title: '另一棵树',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final borrower = await plans.create(
      CreatePlanBudget(
        parentId: other.id,
        title: '借入',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _period(),
      ),
    );
    final loans = InternalLoanUseCase(session: session);
    for (final target in [income.id, borrower.id]) {
      await expectLater(
        loans.lend(
          LendBudgetCapacity(
            lenderNodeId: lender.id,
            borrowerNodeId: target,
            amountCents: 1000,
            repayBy: DateTime(2026, 12, 20),
            issuedOn: DateTime(2026, 12, 15),
          ),
        ),
        throwsArgumentError,
      );
    }
    await expectLater(
      loans.lend(
        LendBudgetCapacity(
          lenderNodeId: lender.id,
          borrowerNodeId: income.id,
          amountCents: 1,
          repayBy: DateTime(2026, 12, 20),
          issuedOn: DateTime(2026, 12, 15),
        ),
      ),
      throwsArgumentError,
    );
    expect(session.internalLoans.loans, isEmpty);
    expect(session.evidence.decisions.whereType<InternalLoanOpened>(), isEmpty);
    expect(session.planBudgetView.byId(lender.id)?.amountCents, 4000);
  });
}
