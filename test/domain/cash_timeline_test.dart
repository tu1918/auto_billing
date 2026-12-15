import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/funding_allocation.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/derive_cash_timeline.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('未来付款先使用已预留资金，不把同一笔钱扣两次', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:现金',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 100000,
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 30000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await FundingAllocationUseCase(session: session).allocate(
      demandId: planId,
      source: const FreeFundsSource(),
      amountCents: 30000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2026, 12),
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 10000,
      expectedAt: DateTime(2026, 11, 25),
      planId: planId,
      commitment: CommitmentKind.committed,
    );

    final timeline = deriveCashTimeline(
      evidence: session.evidence,
      ledger: session.view,
      planning: session.planning,
      budget: session.budgetNow,
      accountTrackingEnabled: true,
      now: session.now,
      end: DateTime(2026, 12),
    );

    expect(timeline.points.first.date, DateTime(2026, 11, 22));
    expect(timeline.points.first.freeFundsCents, 70000);
    expect(
      timeline.points
          .firstWhere((point) => point.date == DateTime(2026, 11, 25))
          .projectedFundsCents,
      70000,
    );
    expect(timeline.lowestProjectedCents, 70000);
  });

  test('未预留的普通支出会降低未来资金，预计收入单列', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:现金',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 100000,
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 20000,
      expectedAt: DateTime(2026, 11, 25),
      commitment: CommitmentKind.committed,
    );
    final advanceId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 50000,
      dueAt: DateTime(2026, 11, 26),
      reason: '代付',
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.receivable,
      title: '待收回款',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 26),
      advanceId: advanceId,
    );

    final timeline = deriveCashTimeline(
      evidence: session.evidence,
      ledger: session.view,
      planning: session.planning,
      budget: session.budgetNow,
      accountTrackingEnabled: true,
      now: session.now,
      end: DateTime(2026, 12),
    );

    expect(timeline.lowestProjectedCents, 80000);
    expect(timeline.conditionalIncomeCents, 50000);
    expect(
      timeline.points
          .firstWhere((point) => point.date == DateTime(2026, 11, 26))
          .projectedFundsCents,
      80000,
    );
  });
}
