// ignore: deprecated_member_use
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
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/capture_review_sheet.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';
import 'package:integration_test/integration_test.dart';

final _at = DateTime(2026, 12, 14, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'it-${_next++}';
}

Future<void> _settle(WidgetTester tester, {int ms = 350}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<LedgerSession> _session() async {
  final store = MemoryStore();
  await store.append([
    RawCaptured(
      id: 'raw-it',
      deviceId: 'dev',
      recordedAt: _at,
      source: CaptureKind.alipayPage,
      payload: '支付截图',
      occurredAt: _at,
      meta: const {'manual': 'true'},
    ),
    Parsed(
      id: 'parsed-it',
      deviceId: 'dev',
      recordedAt: _at,
      rawId: 'raw-it',
      parserVersion: 1,
      drafts: [
        TxnDraft(
          accountHint: '支付宝余额',
          occurredAt: _at,
          amountCents: 1200,
          direction: Direction.outflow,
          counterparty: '便利店',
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

AdvanceActions _actions(LedgerSession session) {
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('待入账选计划并核销待还（iPhone 17 真机尺寸）', (tester) async {
    final session = await _session();
    await AdvanceUseCase(session: session).createPayable(
      externalParty: '小李',
      amountCents: 5000,
    );
    final day = DateTime(2026, 12, 14);
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '12 月房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 120000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 120000)],
        ),
      ),
    );
    final borrow = session.view.borrows.single;
    final txn = session.view.captureReviewTxns.single;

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
                  accountTrackingEnabled: false,
                  advanceActions: _actions(session),
                ),
                child: const Text('打开待入账'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开待入账'));
    await _settle(tester);

    // 选择具体的收支计划。
    await tester.tap(find.byKey(ValueKey('capture-review-plan-${txn.id}')));
    await _settle(tester);
    expect(find.byKey(ValueKey('plan-node-option:${plan.id}')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('plan-node-option:${plan.id}')));
    await _settle(tester);
    expect(find.text('12 月房租'), findsOneWidget);

    // 更多操作 → 核销 → 选对象 → 选部分还款。
    await tester.tap(find.byKey(const ValueKey('capture-review-actions-menu')));
    await _settle(tester);
    expect(find.text('核销'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('capture-review-write-off')));
    await _settle(tester);
    expect(find.text('核销待还'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('write-off-target-${borrow.id}')));
    await _settle(tester);
    expect(find.text('还款方式'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('write-off-method-partial')));
    await _settle(tester);

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.borrows.single.outstandingCents, 3800);
  });
}