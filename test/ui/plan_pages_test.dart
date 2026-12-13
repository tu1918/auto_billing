// test/ui/plan_pages_test.dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/widgets/planning_entry_dialog.dart';
import 'package:flowledger/ui/pages/planning_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> pumpOverview(WidgetTester tester, LedgerSession session) async {
  usePhoneHeight(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: PlanningOverviewPage(session: session)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('PLP-01 联合规划列表平级显示日常预算与专项目标', (tester) async {
    final (session, _) = await planningSession();
    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 5000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 1000000,
    );
    await pumpOverview(tester, session);

    expect(find.text('专项目标'), findsOneWidget);
    expect(find.text('明年项目'), findsOneWidget);
    // 外部 1 万 + 10 期 → 日常月留 4000。
    expect(find.textContaining('4000.00'), findsWidgets);
    expect(find.byKey(const ValueKey('plan-add')), findsOneWidget);
  });

  testWidgets('PLP-02 新建攒钱目标：外部提供与每月需留自动算出', (tester) async {
    final (session, _) = await planningSession();
    await pumpOverview(tester, session);

    await tester.tap(find.byKey(const ValueKey('plan-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('plan-title')), '明年项目');
    await tester.enterText(find.byKey(const ValueKey('plan-target')), '50000');
    await tester.enterText(
      find.byKey(const ValueKey('plan-end')),
      '2027-09-22',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-initial-saved')),
      '10000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-save')));
    await tester.pumpAndSettle();

    final funding = session.planning.fundings.single;
    expect(funding.needCents, 5000000);
    expect(funding.savedCents, 1000000);
    expect(funding.monthlyContributionCents, 400000);
    expect(find.text('明年项目'), findsOneWidget);
  });

  testWidgets('PLP-03 点卡片进详情：显示资金拆解，可记留存、移出成员、结束规划', (tester) async {
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '日本旅行',
        startAt: DateTime(2027, 1, 20),
        endAt: DateTime(2027, 1, 27),
        targetCents: 2000000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
    );
    final flowId = await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 300000,
      expectedAt: DateTime(2027, 1, 20),
      planId: planId,
    );

    await pumpOverview(tester, session);
    await tester.tap(find.byKey(ValueKey('plan-card:$planId')));
    await tester.pumpAndSettle();

    expect(find.text('所需总额'), findsOneWidget);
    expect(find.textContaining('20000.00'), findsWidgets);
    expect(find.text('机票'), findsOneWidget);

    // 记一笔留存。
    await tester.tap(find.byKey(const ValueKey('plan-adjust-saved')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-saved-amount')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-saved-save')));
    await tester.pumpAndSettle();
    expect(session.planning.savedByPlan[planId], 500000);

    // 有未结成员时不能直接结束。
    await tester.tap(find.byKey(const ValueKey('plan-detail-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-close-confirm')));
    await tester.pumpAndSettle();
    // 弹出「还有未结成员」的二次选择，这里先取消。
    expect(find.text('还有未结成员'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.planning.planById(planId)!.closed, isFalse);

    // 移出成员。
    await tester.tap(find.byKey(ValueKey('plan-member-menu:$flowId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出规划'));
    await tester.pumpAndSettle();
    expect(
      session.planning.flows.firstWhere((f) => f.spec.id == flowId).planId,
      isNull,
    );

    // 没有未结成员后可以结束，留存不再保留在资金推导里。
    await tester.tap(find.byKey(const ValueKey('plan-detail-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-close-confirm')));
    await tester.pumpAndSettle();
    expect(session.planning.planById(planId)!.closed, isTrue);
    expect(session.planning.fundingOf(planId), isNull);
  });

  testWidgets('PLP-04 支出型按期直付不显示留存入口', (tester) async {
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '换手机',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2026, 12, 31),
        targetCents: 1200000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    await pumpOverview(tester, session);
    await tester.tap(find.byKey(ValueKey('plan-card:$planId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-adjust-saved')), findsNothing);
  });

  testWidgets('PLP-05 未来收支页只列未归组的即将发生项，支持移入规划；待确认照旧全量', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    final planId = await PlanUseCase(session: session)
        .create(PlanSpec(title: '日本旅行'));
    final planning = PlanningUseCase(session: session);
    final groupedId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 300000,
      expectedAt: DateTime(2026, 12, 10),
      planId: planId,
    );
    final overdueId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '已逾期签证费',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 10),
      planId: planId,
    );
    final freeId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '体检',
      amountCents: 80000,
      expectedAt: DateTime(2026, 12, 12),
    );

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();

    // 归属到规划的即将发生项不在未归组列表里；待确认与未归组项都在。
    expect(find.byKey(ValueKey('planning-flow:$groupedId')), findsNothing);
    expect(find.byKey(ValueKey('planning-flow:$overdueId')), findsOneWidget);
    expect(find.byKey(ValueKey('planning-flow:$freeId')), findsOneWidget);

    // 菜单「移入规划」把体检移入日本旅行后，从即将发生消失。
    await tester.tap(find.byKey(ValueKey('planning-flow-menu:$freeId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入规划'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本旅行').last);
    await tester.pumpAndSettle();

    expect(
      session.planning.flows.firstWhere((f) => f.spec.id == freeId).planId,
      planId,
    );
    expect(find.byKey(ValueKey('planning-flow:$freeId')), findsNothing);
  });

  testWidgets('PLP-06 已结束的规划默认折叠，点开后可见', (tester) async {
    final (session, _) = await planningSession();
    final plans = PlanUseCase(session: session);
    final id = await plans.create(
      PlanSpec(
        title: '旧目标',
        targetCents: 100000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 100000,
    );
    await plans.close(id);

    await pumpOverview(tester, session);
    expect(find.byKey(const ValueKey('plan-closed-toggle')), findsOneWidget);
    expect(find.text('旧目标'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('plan-closed-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('旧目标'), findsOneWidget);
  });

  testWidgets('PLP-10 滚动预测卡复用规划区间并显示缺口角标', (tester) async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)
        .call(name: '零钱', type: AccountType.cash, openingBalanceCents: 2000000);
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '日本旅行',
        startAt: DateTime(2026, 12, 20),
        endAt: DateTime(2027, 1, 10),
        targetCents: 2000000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
      initialSavedCents: 2000000,
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '机票酒店',
      amountCents: 2500000,
      expectedAt: DateTime(2026, 12, 20),
      planId: planId,
    );
    await pumpOverview(tester, session);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('planning-range-selector')),
        matching: find.text('本周'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-year')));
    await tester.pumpAndSettle();

    expect(find.text('分配与滚动预测'), findsOneWidget);
    expect(find.textContaining('自由现金池'), findsOneWidget);
    expect(find.byKey(const ValueKey('forecast-window-30')), findsNothing);
    expect(find.byKey(const ValueKey('forecast-window-90')), findsNothing);
    expect(find.byKey(const ValueKey('forecast-window-365')), findsNothing);
    // 超出留存 5000 的缺口角标。
    expect(find.byKey(ValueKey('plan-conclusion:$planId')), findsOneWidget);
    expect(find.textContaining('缺口'), findsWidgets);
  });

  testWidgets('PLP-11 一次性收支录入有已承诺开关，默认关', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    PlanningEntryInput? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  captured = await showPlanningEntryDialog(
                    context,
                    view: session.view,
                    now: session.now,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('planning-title')),
      '旅行订金',
    );
    await tester.enterText(
      find.byKey(const ValueKey('planning-amount')),
      '300',
    );
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(captured, isNotNull);
    expect(captured!.committed, isFalse);

    // 再开一次，打开已承诺开关后保存。
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('planning-title')), '房租');
    await tester.enterText(
      find.byKey(const ValueKey('planning-amount')),
      '2000',
    );
    await tester.tap(find.byKey(const ValueKey('planning-committed')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(captured!.committed, isTrue);
  });
}
