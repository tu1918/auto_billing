import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/write_off.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/home_page.dart';
import 'package:flowledger/ui/widgets/add_txn_dialog.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';

import '../support/planning_test_support.dart';
import 'fake_device_bridge.dart';
import 'phone_viewport.dart';

final _now = DateTime(2026, 12, 16, 12);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _now;
}

Future<PlanBudgetRef> _createNode(
  LedgerSession session, {
  required String title,
  required PlanBudgetDirection direction,
  required int amountCents,
  PlanBudgetPeriod? period,
}) => PlanBudgetUseCase(session: session).create(
  CreatePlanBudget(
    title: title,
    direction: direction,
    amountCents: amountCents,
    period:
        period ??
        PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
    projection: const PlanBudgetStraightLineProjection(),
  ),
);

/// 弹层的结果在关掉以后才有值，用一个盒子把它带出来。
final class _ResultBox {
  AddTxnResult? result;
}

Future<_ResultBox> _openAddTxn(
  WidgetTester tester,
  LedgerSession session,
) async {
  final box = _ResultBox();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              box.result = await showAddTxnDialog(
                context,
                view: session.view,
                now: session.now,
                accountTrackingEnabled: false,
                planCandidates: (flow, occurredAt) => planCandidatesForEntry(
                  session,
                  flow: flow,
                  occurredAt: occurredAt,
                ),
              );
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return box;
}

void main() {
  test('关联计划按开始时间升序，不显示周期计划期次', () async {
    final (session, _) = await planningSession(now: _now);
    final late = await _createNode(
      session,
      title: '月底计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 20000,
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 20),
        end: DateTime(2026, 12, 20),
      ),
    );
    final early = await _createNode(
      session,
      title: '月初计划',
      direction: PlanBudgetDirection.outflow,
      amountCents: 10000,
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 2),
        end: DateTime(2026, 12, 2),
      ),
    );
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 500000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        maxOccurrences: 2,
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 31),
      ),
    );
    expect(session.planRecurrences.occurrencesOf(ruleId), hasLength(1));

    final candidates = planCandidatesForEntry(
      session,
      flow: FlowKind.expense,
      occurredAt: _now,
    );

    expect(candidates.map((candidate) => candidate.nodeId), [
      early.id,
      late.id,
    ]);
  });

  test('周期计划期次起止同一天，只进核销候选', () async {
    final (session, _) = await planningSession(now: _now);
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '月度房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 500000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 10, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 1, 31),
      ),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(4));
    for (final occurrence in occurrences) {
      expect(occurrence.period.end, occurrence.period.start);
    }
    expect(
      planCandidatesForEntry(session, flow: FlowKind.expense, occurredAt: _now),
      isEmpty,
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 100000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _now,
    );
    final txn = session.view.txnsOf().single;
    expect(txnPlanCandidates(session, txn), isEmpty);

    // 周期期次只用于核销：核销候选里仍然列出未结的期次。
    final targets = writeOffTargets(
      session,
      direction: WriteOffDirection.payable,
    );
    expect(
      targets.whereType<WriteOffPlanTarget>().map((target) => target.node.id),
      containsAll(occurrences.map((occurrence) => occurrence.nodeId)),
    );
  });

  test('预算规则的期次也能选：当下这一期和下一月的预算都在候选里', () async {
    final (session, _) = await planningSession(now: _now);
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '生活费预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.budget),
      ),
    );
    // 创建时只物化到当前期。
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 1),
      ),
    );
    expect(session.planRecurrences.occurrencesOf(ruleId), hasLength(1));

    // 「选计划」前会先把下一期的预算期次补齐物化出来。
    await ensureNextBudgetOccurrences(session);
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(2));
    expect(occurrences.last.period.start, DateTime(2027, 1, 1));

    final candidates = planCandidatesForEntry(
      session,
      flow: FlowKind.expense,
      occurredAt: _now,
    );
    final ids = candidates.map((candidate) => candidate.nodeId).toSet();
    expect(ids, containsAll(occurrences.map((item) => item.nodeId)));
    expect(
      candidates
          .firstWhere((candidate) => candidate.nodeId == occurrences.last.nodeId)
          .periodStart,
      DateTime(2027, 1, 1),
    );
  });

  testWidgets('记一笔可以选下一月的预算期次', (tester) async {
    final (session, _) = await planningSession(now: _now);
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '生活费预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.budget),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 1),
      ),
    );
    await ensureNextBudgetOccurrences(session);
    final next = session.planRecurrences.occurrencesOf(ruleId).last;

    final box = await _openAddTxn(tester, session);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('plan-node-option:${next.nodeId}')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('plan-node-option:${next.nodeId}')));
    await tester.pumpAndSettle();
    expect(find.text('生活费预算'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, '金额（元）'), '30');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(box.result, isA<AddTxnEntry>());
    expect((box.result as AddTxnEntry).input.planLink?.nodeId, next.nodeId);
  });

  testWidgets('记一笔可以选支出预算，并把节点带回流水输入', (tester) async {
    final (session, _) = await planningSession(now: _now);
    final budget = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );
    await _createNode(
      session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 100000,
    );

    final box = await _openAddTxn(tester, session);

    expect(find.byKey(const ValueKey('add-txn-plan-picker')), findsOneWidget);
    expect(find.text('关联计划'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey('plan-node-option:${budget.id}')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('plan-node-option:${budget.id}')));
    await tester.pumpAndSettle();

    expect(find.text('餐饮预算'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, '金额（元）'), '30');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(box.result, isA<AddTxnEntry>());
    expect((box.result as AddTxnEntry).input.planLink?.nodeId, budget.id);
  });

  testWidgets('记一笔的收入也能选择支出预算', (tester) async {
    final (session, _) = await planningSession(now: _now);
    final budget = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );
    final income = await _createNode(
      session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 100000,
    );

    final box = await _openAddTxn(tester, session);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();

    expect(find.text('关联计划'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey('plan-node-option:${income.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('plan-node-option:${budget.id}')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ValueKey('plan-node-option:${income.id}')));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, '金额（元）'), '8000');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(box.result, isA<AddTxnEntry>());
    expect((box.result as AddTxnEntry).input.planLink?.nodeId, income.id);
  });

  testWidgets('不计入与资金转移没有计划入口', (tester) async {
    final (session, _) = await planningSession(now: _now);
    await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );

    await _openAddTxn(tester, session);

    expect(find.byKey(const ValueKey('add-txn-plan-picker')), findsOneWidget);
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-txn-plan-picker')), findsNothing);
  });

  testWidgets('记一笔保存后流水直接归属到选中的计划', (tester) async {
    usePhoneHeight(tester);
    final store = MemoryStore();
    final session = LedgerSession(
      store: store,
      clock: _FixedClock(),
      idGen: PlanningTestIdGen(),
      deviceId: 'test',
    );
    await session.load();
    final budget = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          session: session,
          claim: ClaimAccountUseCase(session: session),
          accountPrefs: AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
          merge: MergeAccountsUseCase(session: session),
          editTxn: EditTxnUseCase(session: session),
          confirmMerge: ConfirmTxnMergeUseCase(session: session),
          rejectMerge: RejectTxnMergeUseCase(session: session),
          linkPaths: LinkPathsUseCase(session: session),
          addTxn: AddTxnUseCase(session: session),
          deleteTxn: DeleteTxnUseCase(session: session),
          dataDirectory: '/data/user/0/online.jjji.flowledger/files/ledger',
          device: FakeDeviceBridge(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tray-tab-home')).first);
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, '金额（元）'), '30');
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('plan-node-option:${budget.id}')));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final txn = session.view.txnsOf().single;
    expect(txn.amountCents, 3000);
    final settlement = session.planFunding.settlements.single;
    expect(settlement.nodeId, budget.id);
    expect(settlement.ledgerTxnId, txn.id);
    expect(settlement.amountCents, 3000);
    expect(session.planFunding.actualPaidByNode(budget.id), 3000);
  });

  testWidgets('已选计划后可以重新打开底部弹层并改选', (tester) async {
    final (session, _) = await planningSession(now: _now);
    final first = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );
    final second = await _createNode(
      session,
      title: '出行预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 80000,
    );
    final box = await _openAddTxn(tester, session);

    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('plan-node-option:${first.id}')));
    await tester.pumpAndSettle();
    expect(find.text('餐饮预算'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('plan-node-option:${second.id}')));
    await tester.pumpAndSettle();
    expect(find.text('出行预算'), findsOneWidget);
    expect(find.text('餐饮预算'), findsNothing);

    await tester.enterText(find.widgetWithText(TextFormField, '金额（元）'), '30');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(box.result, isA<AddTxnEntry>());
    expect((box.result as AddTxnEntry).input.planLink?.nodeId, second.id);
  });

  testWidgets('关联计划弹层不显示周期计划期次', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: _now);
    final budget = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
    );
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '每月房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 500000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 10, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 1, 31),
      ),
    );
    final rent = session.planRecurrences.occurrencesOf(ruleId).first.nodeId;

    await _openAddTxn(tester, session);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      find.byKey(ValueKey('plan-node-option:${budget.id}')),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('plan-node-option:$rent')), findsNothing);
    expect(find.byKey(const ValueKey('linked-plan-load-more')), findsNothing);
  });
}
