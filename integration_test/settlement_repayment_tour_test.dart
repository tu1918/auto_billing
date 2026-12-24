// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/adapters/party_schedule_plan_adapter.dart';
import 'package:flowledger/ui/pages/open_items_page.dart';
import 'package:flowledger/ui/pages/smart_repayment_plans_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:integration_test/integration_test.dart';

final _at = DateTime(2026, 12, 10, 12);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'it-${_next++}';
}

Future<void> _settle(WidgetTester tester, {int ms = 400}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  int seconds = 20,
}) async {
  final sw = Stopwatch()..start();
  while (sw.elapsed.inSeconds < seconds) {
    if (finder.evaluate().isNotEmpty) {
      await _settle(tester, ms: 200);
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
  }
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
      .where((text) => text.isNotEmpty)
      .take(40)
      .toList();
  throw StateError('timeout waiting for $finder; texts=$texts');
}

Future<LedgerSession> _sessionWithBank() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await ClaimAccountUseCase(session: session)(
    name: '银行卡',
    type: AccountType.bankCard,
    openingBalanceCents: 100000,
  );
  return session;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('往来记还款可绑定实际流水，超额归零且结清后流水标已结清', (tester) async {
    final session = await _sessionWithBank();
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createPayable(
      externalParty: '小李',
      amountCents: 5000,
    );
    final repayOpId = await AddTxnUseCase(session: session).call(
      accountHint: '银行卡',
      amountCents: 6000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10, 14),
      counterparty: '还款',
      description: '还小李',
    );
    final repayTxnId = 'manual:$repayOpId';

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: OpenItemsPage(
          session: session,
          accountTrackingEnabled: true,
          initialTab: 1,
        ),
      ),
    );
    await _waitFor(tester, find.byKey(const ValueKey('party-position-小李')));
    await tester.tap(find.byKey(const ValueKey('party-position-小李')));
    await _waitFor(tester, find.byKey(ValueKey('party-settle-${borrowId}')));
    await tester.tap(find.byKey(ValueKey('party-settle-${borrowId}')));
    await _waitFor(
      tester,
      find.byKey(const ValueKey('settle-repay-txn-picker')),
    );

    await tester.tap(find.byKey(const ValueKey('settle-repay-txn-picker')));
    await _waitFor(
      tester,
      find.byKey(ValueKey('settle-repay-txn-$repayTxnId')),
    );
    await tester.tap(find.byKey(ValueKey('settle-repay-txn-$repayTxnId')));
    await _settle(tester);
    expect(find.textContaining('超出欠款部分'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '记还款'),
      ),
    );
    await _settle(tester, ms: 700);

    // 已绑定流水，不再弹未绑定二次确认。
    expect(find.text('未绑定实际还款流水'), findsNothing);
    final settled = session.view.borrows.firstWhere(
      (item) => item.id == borrowId,
    );
    expect(settled.isSettled, isTrue);
    expect(settled.settlements.single.txnId, repayTxnId);
    await tester.scrollUntilVisible(
      find.textContaining('还款 · 已结清'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('还款 · 已结清'), findsOneWidget);
    await _settle(tester, ms: 600);
  });

  testWidgets('未绑定记还款需二次确认，结清后排期期次一并标记已结清', (tester) async {
    final session = await _sessionWithBank();
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createPayable(
      externalParty: '小王',
      amountCents: 3000,
      accountId: 'acct:银行卡',
    );
    final partyId = session.view.parties.byName('小王')!.id;
    await createPartySchedule(
      session: session,
      partyId: partyId,
      receivable: false,
      draft: PartyScheduleDraft(
        amountCents: 3000,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    );
    final node = session.planBudgetView.nodes.singleWhere(
      (item) => item.title == '待还 · 小王',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: OpenItemsPage(
          session: session,
          accountTrackingEnabled: true,
          initialTab: 1,
        ),
      ),
    );
    await _waitFor(tester, find.byKey(const ValueKey('party-position-小王')));
    await tester.tap(find.byKey(const ValueKey('party-position-小王')));
    await _waitFor(tester, find.byKey(ValueKey('party-settle-${borrowId}')));
    await tester.tap(find.byKey(ValueKey('party-settle-${borrowId}')));
    await _waitFor(
      tester,
      find.byKey(const ValueKey('settle-repay-txn-picker')),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '记还款'),
      ),
    );
    await _waitFor(tester, find.text('未绑定实际还款流水'));
    await tester.tap(find.byKey(const ValueKey('settle-repay-confirm')));
    await _settle(tester, ms: 800);

    expect(session.view.borrows.single.isSettled, isTrue);
    expect(session.planFunding.actualPaidByNode(node.id), 3000);
    await _waitFor(tester, find.textContaining('已结清'));
    await tester.scrollUntilVisible(
      find.textContaining('还款 · 已结清'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('还款 · 已结清'), findsOneWidget);
    await _settle(tester, ms: 600);
  });

  testWidgets('智能还款去冻结文案，绑定流水记还款并把超额记成溢缴款', (tester) async {
    final session = await _sessionWithBank();
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final chargeId = await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 8800,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 4),
      counterparty: '便利店',
      description: '消费',
    );
    await plans.assignExpense(
      txnId: 'manual:$chargeId',
      profileId: huabeiRepaymentPlanId,
    );
    final repayOpId = await AddTxnUseCase(session: session).call(
      accountHint: '银行卡',
      amountCents: 10000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10, 14),
      counterparty: '花呗还款',
      description: '还款',
    );
    final repayTxnId = 'manual:$repayOpId';

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: SmartRepaymentPlansPage(session: session),
      ),
    );
    await _waitFor(tester, find.text('花呗'));
    expect(find.textContaining('已出账'), findsWidgets);
    expect(find.textContaining('并冻结'), findsNothing);

    final occurrence = session.smartRepaymentPlans.occurrences.single;
    await tester.tap(
      find.byKey(ValueKey('smart-repayment-pay-${occurrence.id}')),
    );
    await _waitFor(
      tester,
      find.byKey(const ValueKey('smart-repayment-txn-picker')),
    );
    await tester.tap(find.byKey(const ValueKey('smart-repayment-txn-picker')));
    await _waitFor(
      tester,
      find.byKey(ValueKey('smart-repayment-bind-txn-$repayTxnId')),
    );
    await tester.tap(
      find.byKey(ValueKey('smart-repayment-bind-txn-$repayTxnId')),
    );
    await _settle(tester);
    expect(find.textContaining('超出剩余应还 ¥ 12.00 会自动记为溢缴款'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '记还款'),
      ),
    );
    await _settle(tester, ms: 900);

    expect(session.smartRepaymentPlans.occurrences.single.isSettled, isTrue);
    expect(session.view.balancesCents['acct:银行卡'], 90000);
    expect(session.view.balancesCents[huabeiPlanAccountId], 1200);
    expect(find.text('已结清 ¥ 88.00'), findsWidgets);
    await _settle(tester, ms: 600);
  });
}
