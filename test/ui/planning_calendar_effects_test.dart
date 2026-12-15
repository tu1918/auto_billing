import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/funding_allocation.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/widgets/planning_calendar_card.dart';

import '../support/planning_test_support.dart';

void main() {
  test('预算安排进入整段影响区间的日历，而不是只在开始日出现', () async {
    final (session, _) = await planningSession();
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11),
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
      source: SpendingAllowanceSource(budgetId),
      amountCents: 30000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2026, 12),
    );

    final entries = planningCalendarEntriesForSession(
      session: session,
      flows: session.planning.flows,
    );
    final entry = entries.singleWhere((entry) => entry.kindLabel == '预算安排');

    expect(entry.title, contains('旅行'));
    expect(entry.date, DateTime(2026, 11));
    expect(entry.endDate, DateTime(2026, 12));
    expect(entry.tag, '只减少消费额度');
  });

  test('资金预留进入区间，指定未来收入保持条件性标签', () async {
    final (session, _) = await planningSession();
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
      amountCents: 20000,
      startsOn: DateTime(2026, 11, 22),
      endsOn: DateTime(2026, 12, 20),
    );

    final entry = planningCalendarEntriesForSession(
      session: session,
      flows: session.planning.flows,
    ).single;

    expect(entry.kindLabel, '资金预留');
    expect(entry.endDate, DateTime(2026, 12, 20));
    expect(entry.tag, '占用可支配资金');
  });
}
