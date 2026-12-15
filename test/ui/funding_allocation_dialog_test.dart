import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/ui/pages/plan_detail_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('计划详情可以明确预留资金，保存前不会改变余额', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:cash',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 50000,
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        endAt: DateTime(2027, 2),
        targetCents: 30000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlanDetailPage(session: session, planId: planId),
      ),
    );
    await tester.pumpAndSettle();

    final arrange = find.byKey(const ValueKey('plan-arrange-funding'));
    await tester.ensureVisible(arrange);
    await tester.tap(arrange);
    await tester.pumpAndSettle();
    expect(session.fundingAllocations, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('funding-allocation-amount')),
      '100',
    );
    await tester.tap(find.byKey(const ValueKey('funding-allocation-save')));
    await tester.pumpAndSettle();

    expect(session.fundingAllocations, hasLength(1));
    expect(session.fundingAllocations.single.source, isA<FreeFundsSource>());
    expect(session.fundingAllocations.single.amountCents, 10000);
    expect(session.spendingGuidance.freeFunds.cents, 40000);
  });
}
