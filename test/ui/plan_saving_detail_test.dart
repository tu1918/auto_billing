import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/pages/plan_detail_page.dart';

import '../support/planning_test_support.dart';

void main() {
  testWidgets('专项目标详情展示存入明细，并可带来源记一笔留存', (tester) async {
    final (session, _) = await planningSession();
    final goalId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '换电脑',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2027, 6, 1),
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 100000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlanDetailPage(session: session, planId: goalId),
      ),
    );
    await tester.pumpAndSettle();

    // 期初留存是一条明细，不再是单独的「已留存」数字。
    expect(find.textContaining('期初留存'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('plan-adjust-saved')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-saved-amount')),
      '50',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-saved-note')),
      '本月结余',
    );
    await tester.tap(find.byKey(const ValueKey('plan-saved-save')));
    await tester.pumpAndSettle();

    expect(session.planSavingLedger.savedCentsOf(goalId), 105000);
    expect(session.planSavingLedger.recordsOf(goalId), hasLength(2));
    expect(find.textContaining('本月结余'), findsOneWidget);
    expect(find.textContaining('自由资金'), findsWidgets);
  });
}
