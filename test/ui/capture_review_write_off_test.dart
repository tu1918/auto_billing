import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/capture_review_sheet.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';

import 'phone_viewport.dart';

final _at = DateTime(2026, 12, 14, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'wo-ui-${_next++}';
}

Future<LedgerSession> _captureSession({
  required int amountCents,
  bool income = false,
}) async {
  final store = MemoryStore();
  final direction = income ? Direction.inflow : Direction.outflow;
  await store.append([
    RawCaptured(
      id: 'raw-wo',
      deviceId: 'dev',
      recordedAt: _at,
      source: CaptureKind.alipayPage,
      payload: '支付截图',
      occurredAt: _at,
      meta: const {'manual': 'true'},
    ),
    Parsed(
      id: 'parsed-wo',
      deviceId: 'dev',
      recordedAt: _at,
      rawId: 'raw-wo',
      parserVersion: 1,
      drafts: [
        TxnDraft(
          accountHint: '支付宝余额',
          occurredAt: _at,
          amountCents: amountCents,
          direction: direction,
          counterparty: income ? '付款方' : '便利店',
          description: '支付宝页面',
          externalId: null,
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: 0,
        ),
      ],
      issues: const [],
    ),
  ], base: 0);
  final session = LedgerSession(
    store: store,
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

AdvanceActions _advanceActions(LedgerSession session) {
  final advances = AdvanceUseCase(session: session);
  return AdvanceActions(
    markReimbursable:
        ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
          budgetId,
        }) => advances.markReimbursable(
          txnId: txnId,
          externalParty: externalParty,
          dueAt: dueAt,
          reason: reason,
          settleToOrigin: settleToOrigin,
          budgetId: budgetId,
        ),
    markPayable:
        ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
        }) => advances.markPayable(
          txnId: txnId,
          externalParty: externalParty,
          dueAt: dueAt,
          reason: reason,
          settleToOrigin: settleToOrigin,
        ),
    settle: ({required borrowId, required amountCents, txnId}) =>
        advances.settle(borrowId: borrowId, amountCents: amountCents, txnId: txnId),
    close: advances.close,
    cancel: advances.cancel,
  );
}

Future<void> _openSheet(
  WidgetTester tester,
  LedgerSession session, {
  required bool accountTrackingEnabled,
  AdvanceActions? advanceActions,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => showCaptureReviewSheet(
                context,
                session: session,
                editTxn: EditTxnUseCase(session: session),
                accountTrackingEnabled: accountTrackingEnabled,
                advanceActions: advanceActions,
              ),
              child: const Text('打开待入账'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开待入账'));
  await tester.pumpAndSettle();
}

Future<void> _openWriteOffMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('capture-review-actions-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('capture-review-write-off')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('待入账可以选择具体的收支计划，入账后写入计划归属', (tester) async {
    usePhoneHeight(tester);
    final session = await _captureSession(amountCents: 1200);
    final txn = session.view.captureReviewTxns.single;
    final day = DateTime(2026, 12, 14);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '12 月房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 120000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(day: day, amountCents: 120000),
          ],
        ),
      ),
    );

    await _openSheet(tester, session, accountTrackingEnabled: false);
    expect(find.text('计划'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('capture-review-plan-${txn.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('plan-node-option:${ref.id}')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(ValueKey('capture-review-plan-value-${txn.id}')),
          )
          .data,
      '12 月房租',
    );

    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    final saved = session.view.txnsOf().single;
    final links = txnPlanLinks(session, saved);
    expect(links.single.nodeId, ref.id);
    expect(links.single.amountCents, 1200);
  });

  testWidgets('支出核销待还：金额等于欠款时直接核销，不选还款方式', (tester) async {
    usePhoneHeight(tester);
    final session = await _captureSession(amountCents: 1200);
    await AdvanceUseCase(session: session).createPayable(
      externalParty: '小李',
      amountCents: 1200,
    );
    await _openSheet(
      tester,
      session,
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(session),
    );

    await tester.tap(find.byKey(const ValueKey('capture-review-actions-menu')));
    await tester.pumpAndSettle();
    expect(find.text('核销'), findsOneWidget);
    expect(find.text('待还 · 选对象'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('capture-review-write-off')));
    await tester.pumpAndSettle();
    expect(find.text('核销待还'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小李')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('还款方式'), findsNothing);
    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.borrows.single.isSettled, isTrue);
    expect(session.view.borrows.single.repaidCents, 1200);
  });

  testWidgets('支出核销待还：金额小于欠款时选部分还款', (tester) async {
    usePhoneHeight(tester);
    final session = await _captureSession(amountCents: 1200);
    await AdvanceUseCase(session: session).createPayable(
      externalParty: '小李',
      amountCents: 5000,
    );
    await _openSheet(
      tester,
      session,
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(session),
    );

    await _openWriteOffMenu(tester);
    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小李')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('还款方式'), findsOneWidget);
    expect(find.text('部分还款'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('write-off-method-partial')));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.borrows.single.outstandingCents, 3800);
    expect(session.view.borrows.single.repaidCents, 1200);
  });

  testWidgets('支出核销待还：超出待还金额时提示且不写入核销', (tester) async {
    usePhoneHeight(tester);
    final session = await _captureSession(amountCents: 1200);
    await AdvanceUseCase(session: session).createPayable(
      externalParty: '小李',
      amountCents: 500,
    );
    await _openSheet(
      tester,
      session,
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(session),
    );

    await _openWriteOffMenu(tester);
    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小李')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pumpAndSettle();

    expect(find.textContaining('超出待还金额'), findsWidgets);
    expect(session.view.captureReviewTxns, hasLength(1));
    expect(session.view.borrows.single.outstandingCents, 500);
    expect(find.byKey(const ValueKey('write-off-method-partial')), findsNothing);
  });

  testWidgets('收入核销待收：按未收余额封顶，不区分超出不足', (tester) async {
    usePhoneHeight(tester);
    final session = await _captureSession(amountCents: 2000, income: true);
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 1200,
    );
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(
      tester,
      session,
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(session),
    );

    await tester.tap(find.byKey(const ValueKey('capture-review-actions-menu')));
    await tester.pumpAndSettle();
    expect(find.text('待收 · 选对象'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('capture-review-write-off')));
    await tester.pumpAndSettle();
    expect(find.text('核销待收'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小王')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.borrows.single.isSettled, isTrue);
    expect(session.view.borrows.single.repaidCents, 1200);
    final saved = session.view.txnsOf().singleWhere((item) => item.id == txn.id);
    expect(saved.advanceRole, AdvanceRole.settlement);
  });

  testWidgets('支出核销待还：金额小于欠款选分期时，剩余欠款生成还款排期', (tester) async {
    usePhoneHeight(tester);
    final session = await _captureSession(amountCents: 1200);
    await AdvanceUseCase(session: session).createPayable(
      externalParty: '小李',
      amountCents: 5000,
    );
    await _openSheet(
      tester,
      session,
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(session),
    );

    await _openWriteOffMenu(tester);
    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小李')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('write-off-method-installment')));
    await tester.pumpAndSettle();

    // 先在托盘选「周期 / 分期排期」，再进只填该类型字段的创建页。
    await tester.tap(
      find.byKey(const ValueKey('party-schedule-kind-recurring')),
    );
    await tester.pumpAndSettle();
    // 还款排期创建页：每期金额预填剩余未结 38.00，开始日默认下月同一天。
    expect(find.byKey(const ValueKey('party-schedule-save')), findsOneWidget);
    expect(find.text('38.00'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('party-schedule-occurrences')),
      '2',
    );
    await tester.tap(find.byKey(const ValueKey('party-schedule-save')));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.borrows.single.outstandingCents, 3800);
    final party = session.view.parties.byName('小李');
    expect(party, isNotNull);
    final rules = session.planRecurrences.current.values.where(
      (rule) =>
          rule.defaults.usage == PlanUsage.due &&
          rule.defaults.counterpartyId == party!.id,
    );
    expect(rules, hasLength(1));
    expect(rules.single.amountCents, 3800);
    final dueNodes = session.planBudgetView.nodes.where((node) {
      final policy = session.planSemantics.of(node.id);
      return policy?.usage == PlanUsage.due &&
          policy?.counterpartyId == party!.id;
    });
    expect(dueNodes, isNotEmpty);
  });
}