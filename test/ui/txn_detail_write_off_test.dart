// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';
import 'package:flowledger/ui/widgets/txn_write_off.dart';

import 'phone_viewport.dart';

final _at = DateTime(2026, 12, 14, 12);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'detail-wo-${_next++}';
}

TxnDetailActions _noopActions() => (
  setFlow: (_) async {},
  setTransfer: ({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  }) async {},
  setAccount: (_) async {},
  setCounterparty: (_) async {},
  setDetails: ({String? title, int? amountCents, String? description}) async {},
  setCategory: (_) async {},
  delete: () async {},
  onChanged: null,
);

Future<LedgerSession> _session() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:零钱',
    name: '零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 100000,
  );
  return session;
}

/// 截图识别出来的待入账流水：needsReview = true。
Future<LedgerSession> _captureSession() async {
  final store = MemoryStore();
  await store.append([
    RawCaptured(
      id: 'raw-detail',
      deviceId: 'dev',
      recordedAt: _at,
      source: CaptureKind.alipayPage,
      payload: '支付截图',
      occurredAt: _at,
      meta: const {'manual': 'true'},
    ),
    Parsed(
      id: 'parsed-detail',
      deviceId: 'dev',
      recordedAt: _at,
      rawId: 'raw-detail',
      parserVersion: 1,
      drafts: [
        TxnDraft(
          accountHint: '支付宝余额',
          occurredAt: _at,
          amountCents: 2800,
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

Future<void> _pumpDetail(
  WidgetTester tester,
  LedgerSession session, {
  required Txn txn,
  required Future<bool> Function(BuildContext context, Txn txn) onWriteOff,
  Future<void> Function(Txn txn)? onConfirmEntry,
}) async {
  usePhoneHeight(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(),
      home: Builder(
        builder: (outerContext) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showTxnDetailSheet(
                outerContext,
                txn: txn,
                view: session.view,
                actions: _noopActions(),
                actionsFor: (_) => _noopActions(),
                planLinkActions: txnPlanLinkActionsFor(session),
                onWriteOff: (target) => onWriteOff(outerContext, target),
                onConfirmEntry: onConfirmEntry,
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

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('流水详情更多操作可以把支出核销到周期期次', (tester) async {
    final session = await _session();
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 31),
      ),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 100000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _at,
      counterparty: '房东',
      description: '房租',
    );
    final txn = session.view.txnsOf().single;
    final node = session.planBudgetView.nodes.single;

    await _pumpDetail(
      tester,
      session,
      txn: txn,
      onWriteOff: (context, target) => runTxnWriteOff(
        context,
        session: session,
        txnId: target.id,
        income: target.flow == FlowKind.income,
        amountCents: target.amountCents,
      ),
    );
    await _openMenu(tester);

    // 普通流水没有「确认入账」，但有「核销」。
    expect(find.byKey(const ValueKey('txn-confirm-entry')), findsNothing);
    expect(find.byKey(const ValueKey('txn-write-off')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-write-off')));
    await tester.pumpAndSettle();

    expect(find.text('核销待还'), findsOneWidget);
    expect(find.textContaining('周期期次'), findsNothing);
    // 点对象：按金额自动匹配这个对象名下的期次条目。
    await tester.tap(find.byKey(ValueKey('write-off-object-rule:$ruleId')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('write-off-item-${node.id}')), findsOneWidget);
    expect(find.textContaining('周期期次'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(session.projectionQueries.effectivePaidCentsOf(node.id), 100000);
    expect(
      find.descendant(of: find.byType(SnackBar), matching: find.text('已核销')),
      findsOneWidget,
    );
    // 核销到周期期次：详情里留下「已核销」标记，期次本身不进「关联的计划」。
    expect(
      find.byKey(const ValueKey('txn-write-off-marks')),
      findsOneWidget,
    );
    expect(find.textContaining('房租 · 12.01'), findsOneWidget);
  });

  testWidgets('待入账流水详情更多操作有确认入账', (tester) async {
    final session = await _captureSession();
    final txn = session.view.captureReviewTxns.single;
    expect(txn.needsReview, isTrue);

    await _pumpDetail(
      tester,
      session,
      txn: txn,
      onWriteOff: (context, target) async => false,
      onConfirmEntry: (target) => EditTxnUseCase(session: session)(
        txnId: target.id,
        completeReview: true,
      ),
    );
    await _openMenu(tester);

    final confirm = find.byKey(const ValueKey('txn-confirm-entry'));
    expect(confirm, findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(session.view.txnsOf().single.needsReview, isFalse);
    expect(session.view.captureReviewTxns, isEmpty);
    expect(find.text('已确认入账'), findsOneWidget);
  });
}
