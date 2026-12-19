// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

TxnDetailActions _noopActions() => (
  setFlow: (_) async {},
  setTransfer: ({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  }) async {},
  setAccount: (_) async {},
  setCounterparty: (_) async {},
  setCategory: (_) async {},
  setDetails: ({String? title, int? amountCents, String? description}) async {},
  delete: () async {},
  onChanged: null,
);

Future<void> _pumpDetail(
  WidgetTester tester, {
  required LedgerSession session,
  required Txn txn,
  required TxnPlanLinkActions actions,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showTxnDetailSheet(
                context,
                txn: txn,
                view: session.view,
                actions: _noopActions(),
                planLinkActions: actions,
              ),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开详情'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<PlanBudgetRef> _createNode(
  LedgerSession session, {
  required String title,
  required PlanBudgetDirection direction,
  required int amountCents,
  required DateTime start,
  required DateTime end,
}) => PlanBudgetUseCase(session: session).create(
  CreatePlanBudget(
    title: title,
    direction: direction,
    amountCents: amountCents,
    period: PlanBudgetPeriod(start: start, end: end),
    projection: const PlanBudgetStraightLineProjection(),
  ),
);

void main() {
  testWidgets('流水详情可以选计划，只写结算记录，不写流水、不动余额', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 12),
      counterparty: '便利店',
      description: '午饭',
    );
    final txn = session.view.txns.single;

    // 方向一致的支出计划。
    final food = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
      start: DateTime(2026, 12, 15),
      end: DateTime(2026, 12, 20),
    );
    // 收入计划也可跨方向关联；已封存预算无效，期间外的上月预算仍能用于补录。
    final income = await _createNode(
      session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 100000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final old = await _createNode(
      session,
      title: '上月预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
      start: DateTime(2026, 11, 1),
      end: DateTime(2026, 11, 30),
    );
    final closed = await _createNode(
      session,
      title: '已封存预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
      start: DateTime(2026, 12, 15),
      end: DateTime(2026, 12, 20),
    );
    await PlanBudgetUseCase(session: session).seal(
      SealPlanBudget(nodeId: closed.id, effectiveOn: DateTime(2026, 12, 16)),
    );

    await _pumpDetail(
      tester,
      session: session,
      txn: txn,
      actions: txnPlanLinkActionsFor(session),
    );

    final balanceBefore = session.view.balancesCents[accountId];
    final txnCountBefore = session.view.txns.length;

    expect(find.byKey(const ValueKey('txn-plan-link')), findsOneWidget);
    expect(find.text('选计划'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-plan-link')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey('txn-plan-link-node:${food.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('txn-plan-link-node:${income.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('txn-plan-link-node:${old.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('txn-plan-link-node:${closed.id}')),
      findsNothing,
    );

    await tester.tap(find.byKey(ValueKey('txn-plan-link-node:${food.id}')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('txn-plan-link-amount')),
      '120',
    );
    await tester.tap(find.byKey(const ValueKey('txn-plan-link-confirm')));
    await tester.pumpAndSettle();

    final settlement = session.planFunding.settlements.single;
    expect(settlement.nodeId, food.id);
    expect(settlement.ledgerTxnId, txn.id);
    expect(settlement.amountCents, 12000);
    expect(settlement.path, contains(food.id));
    expect(session.planFunding.actualPaidByNode(food.id), 12000);
    // 归属不重复记账：不写新流水，也不改变余额。
    expect(session.view.txns, hasLength(txnCountBefore));
    expect(session.view.balancesCents[accountId], balanceBefore);

    // 详情里的计划行显示已归属的计划与金额。
    expect(find.text('餐饮预算 · ¥ 120.00'), findsOneWidget);

    // 再点一次会打开底部弹层，默认编辑当前计划，也可以切换为追加归属。
    await tester.tap(find.byKey(const ValueKey('txn-plan-link')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('更换当前计划归属'), findsOneWidget);
    expect(find.textContaining('当前：餐饮预算'), findsOneWidget);
    expect(find.text('更换计划'), findsOneWidget);
    expect(find.text('再关联一个'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('txn-plan-link-amount')))
          .controller
          ?.text,
      '120.00',
    );

    await tester.tap(find.text('再关联一个'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('txn-plan-link-amount')))
          .controller
          ?.text,
      '180.00',
    );
    await tester.tap(find.byKey(ValueKey('txn-plan-link-node:${income.id}')));
    await tester.tap(find.byKey(const ValueKey('txn-plan-link-confirm')));
    await tester.pumpAndSettle();

    expect(
      session.planFunding.settlements.map(
        (item) => (item.nodeId, item.amountCents),
      ),
      unorderedEquals([(food.id, 12000), (income.id, 18000)]),
    );
    expect(find.text('2 个计划 · ¥ 300.00'), findsOneWidget);

    // 全额归属后仍可重新打开弹层，并把已有归属整体换到另一个计划。
    await tester.tap(find.byKey(const ValueKey('txn-plan-link')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.textContaining('当前：2 个计划 · ¥ 300.00'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('txn-plan-link-node:${old.id}')));
    await tester.tap(find.byKey(const ValueKey('txn-plan-link-confirm')));
    await tester.pumpAndSettle();

    final replaced = session.planFunding.settlements.single;
    expect(replaced.nodeId, old.id);
    expect(replaced.amountCents, 30000);
    expect(session.planFunding.actualPaidByNode(food.id), 0);
    expect(session.planFunding.actualPaidByNode(income.id), 0);
    expect(session.planFunding.actualPaidByNode(old.id), 30000);
    expect(find.text('上月预算 · ¥ 300.00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-plan-link')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-plan-link-clear')));
    await tester.pumpAndSettle();
    expect(session.planFunding.settlements, isEmpty);
    expect(find.text('选计划'), findsOneWidget);
  });

  test('候选包含任意方向的有效计划，期间外也可用于补录或提前结算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 12),
    );
    final txn = session.view.txns.single;
    final inside = await _createNode(
      session,
      title: '本月预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final income = await _createNode(
      session,
      title: '收入计划',
      direction: PlanBudgetDirection.inflow,
      amountCents: 50000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final future = await _createNode(
      session,
      title: '下月预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
      start: DateTime(2027, 1, 1),
      end: DateTime(2027, 1, 31),
    );

    final candidates = txnPlanCandidates(session, txn);
    expect(
      candidates.map((value) => value.nodeId),
      unorderedEquals([inside.id, income.id, future.id]),
    );

    // 不计入收支的流水不能选计划。
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.excluded,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 12),
    );
    final transfer = session.view.txns.firstWhere(
      (value) => value.flow == FlowKind.excluded,
    );
    expect(txnPlanCandidates(session, transfer), isEmpty);
  });

  test('流水已归属的计划按节点合并金额', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 12),
    );
    final txn = session.view.txns.single;
    final node = await _createNode(
      session,
      title: '餐饮预算',
      direction: PlanBudgetDirection.outflow,
      amountCents: 50000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final actions = txnPlanLinkActionsFor(session);
    await actions.link(txn, node.id, 10000);
    await actions.link(txn, node.id, 5000);

    final links = txnPlanLinks(session, txn);
    expect(links, hasLength(1));
    expect(links.single.nodeId, node.id);
    expect(links.single.title, '餐饮预算');
    expect(links.single.amountCents, 15000);
  });
}
