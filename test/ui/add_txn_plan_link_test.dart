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
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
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
}) => PlanBudgetUseCase(session: session).create(
  CreatePlanBudget(
    title: title,
    direction: direction,
    amountCents: amountCents,
    period: PlanBudgetPeriod(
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
    expect(find.text('支出预算'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('plan-node-option:${budget.id}')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('plan-node-option:${budget.id}')));
    await tester.pumpAndSettle();

    expect(find.text('餐饮预算'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '30',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(box.result, isA<AddTxnEntry>());
    expect(
      (box.result as AddTxnEntry).input.planLink?.nodeId,
      budget.id,
    );
  });

  testWidgets('记一笔的收入只列收入计划', (tester) async {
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

    expect(find.text('收入计划'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('plan-node-option:${income.id}')), findsOneWidget);
    expect(
      find.byKey(ValueKey('plan-node-option:${budget.id}')),
      findsNothing,
    );

    await tester.tap(find.byKey(ValueKey('plan-node-option:${income.id}')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '8000',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(box.result, isA<AddTxnEntry>());
    expect(
      (box.result as AddTxnEntry).input.planLink?.nodeId,
      income.id,
    );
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
          accountPrefs: AccountPrefsUseCase(
            store: MemoryAccountPrefsStore(),
          ),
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

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '30',
    );
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('plan-node-option:${budget.id}')));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final txn = session.view.txns.single;
    expect(txn.amountCents, 3000);
    final settlement = session.planFunding.settlements.single;
    expect(settlement.nodeId, budget.id);
    expect(settlement.ledgerTxnId, txn.id);
    expect(settlement.amountCents, 3000);
    expect(session.planFunding.actualPaidByNode(budget.id), 3000);
  });
}
