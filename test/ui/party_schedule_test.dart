// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/adapters/party_schedule_plan_adapter.dart';
import 'package:flowledger/ui/pages/party_detail_page.dart';
import 'package:flowledger/ui/pages/plan_management_page.dart';

final _now = DateTime(2026, 12, 1, 12);

final class _Clock implements Clock {
  @override
  DateTime now() => _now;
}

final class _Ids implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> _session() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _Clock(),
    idGen: _Ids(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  testWidgets('对象详情页有待收排期区块，没有排期的余额标成未排期', (tester) async {
    final session = await _session();
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PartyDetailPage(session: session, partyName: '小王'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('收款排期'), findsOneWidget);
    expect(find.byKey(const ValueKey('party-schedule-add')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('party-schedule-unscheduled')),
      findsOneWidget,
    );
    expect(find.text('未排期 ¥ 100.00'), findsOneWidget);
    // 记一笔待收本身不生成任何计划。
    expect(session.planBudgetView.nodes, isEmpty);
  });

  testWidgets('排期弹窗不填开始日保存后只提示未排期，不写计划', (tester) async {
    final session = await _session();
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PartyDetailPage(session: session, partyName: '小王'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('party-schedule-add')));
    await tester.pumpAndSettle();
    // 先在托盘选类型，再进入一次性排期的独立创建页。
    expect(find.text('添加收款排期'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('party-schedule-kind-once')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('party-schedule-amount')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('party-schedule-amount')),
      '100',
    );
    await tester.tap(find.byKey(const ValueKey('party-schedule-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('未排期'), findsWidgets);
    expect(session.planBudgetView.nodes, isEmpty);
    expect(session.planRecurrences.current, isEmpty);
  });

  testWidgets('周期排期在对象页只占一条规则行，未排期扣掉规则剩余期次', (tester) async {
    final session = await _session();
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );
    final partyId = session.view.parties.byName('小王')!.id;
    await createPartySchedule(
      session: session,
      partyId: partyId,
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 1000,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.monthly,
        occurrences: 3,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PartyDetailPage(session: session, partyName: '小王'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('待收 · 小王'), findsOneWidget);
    expect(find.textContaining('每月'), findsOneWidget);
    expect(find.text('未排期 ¥ 70.00'), findsOneWidget);
  });

  testWidgets('对象排期期次显示在对象页，但不混进计划管理', (tester) async {
    final session = await _session();
    final advances = AdvanceUseCase(session: session);
    await advances.createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );
    await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '工资',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final partyId = session.view.parties.byName('小王')!.id;
    await createPartySchedule(
      session: session,
      partyId: partyId,
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 10000,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PartyDetailPage(session: session, partyName: '小王'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('待收 · 小王'), findsOneWidget);
    expect(find.text('2026-12-20'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanManagementView(session: session, bottomInset: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('工资'), findsOneWidget);
    expect(find.text('待收 · 小王'), findsNothing);
  });

  testWidgets('对象的周期排期是待收待还规则，也不进计划管理的周期计划列表', (tester) async {
    final session = await _session();
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );
    await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '工资',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final partyId = session.view.parties.byName('小王')!.id;
    await createPartySchedule(
      session: session,
      partyId: partyId,
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 1000,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.monthly,
        occurrences: 3,
      ),
    );
    // 周期排期落的是一条待收待还规则，而不是普通周期计划。
    expect(session.planRecurrences.current, isNotEmpty);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanManagementView(session: session, bottomInset: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('工资'), findsOneWidget);
    expect(find.text('待收 · 小王'), findsNothing);
  });

  testWidgets('欠条结清后对应排期期次一并标记已结清', (tester) async {
    final session = await _session();
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );
    final partyId = session.view.parties.byName('小王')!.id;
    await createPartySchedule(
      session: session,
      partyId: partyId,
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 10000,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    );
    final node = session.planBudgetView.nodes.singleWhere(
      (item) => item.title == '待收 · 小王',
    );
    expect(session.planFunding.actualReceivedByNode(node.id), 0);

    // 不绑定流水直接记收回，欠条与排期期次一起结清。
    await advances.settle(borrowId: borrowId, amountCents: 10000);
    expect(session.view.borrows.single.isSettled, isTrue);
    expect(session.planFunding.actualReceivedByNode(node.id), 10000);

    await tester.pumpWidget(
      MaterialApp(
        home: PartyDetailPage(session: session, partyName: '小王'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已结清'), findsOneWidget);
  });
}
