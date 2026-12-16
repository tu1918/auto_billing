// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/pages/party_detail_page.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';
import 'package:flowledger/ui/planning/planning_ledger.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

PlanningLedger _december(LedgerSession session) => buildPlanningLedger(
  session: session,
  period: ReportPeriod.covering(
    DateTime(2026, 12, 16),
    ReportPeriodUnit.month,
  ),
);

List<PlanningEntry> _due(PlanningLedger ledger) => [
  for (final entry in ledger.entries)
    if (entry.tag == PlanningEntryTag.due) entry,
];

/// 记一笔支出并标记为垫付，返回欠条 id。
Future<String> _advance(
  LedgerSession session, {
  String party = 'minimax',
  int amountCents = 4800,
  DateTime? dueAt,
  DateTime? at,
}) async {
  await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: amountCents,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: at ?? DateTime(2026, 12, 16, 15, 28),
    counterparty: party,
    description: party,
  );
  final txn = session.view.txns.last;
  await AdvanceUseCase(session: session).markReimbursable(
    txnId: txn.id,
    externalParty: party,
    dueAt: dueAt,
  );
  return session.view.borrows.last.id;
}

void main() {
  test('待收待还按对象聚合，金额是对象名下每笔债的未结合计', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 4800);
    await _advance(session, amountCents: 2000, at: DateTime(2026, 12, 16, 16));

    final entries = _due(_december(session));
    expect(entries, hasLength(1));
    expect(entries.single.amountCents, 6800);
    expect(entries.single.title, 'minimax');
    expect(entries.single.meta, '2 笔 · 没有具体的结清时间');
    expect(entries.single.source, isA<BorrowGroupEntrySource>());
  });

  test('不同对象各占一条', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, party: 'minimax');
    await _advance(session, party: '模捷作', at: DateTime(2026, 12, 16, 16));

    final entries = _due(_december(session));
    expect(entries, hasLength(2));
    expect(
      entries.map((entry) => entry.title).toSet(),
      {'minimax', '模捷作'},
    );
  });

  test('没约定归还日期的垫付进未排期，不按日期消失', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session);

    final ledger = _december(session);
    final entry = _due(ledger).single;
    expect(entry.start, isNull);
    expect(entry.end, isNull);
    expect(ledger.undatedEntries.map((item) => item.id), contains(entry.id));
    expect(entry.meta, '1 笔 · 没有具体的结清时间');
  });

  test('约定归还日期的欠条落在那一天', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, dueAt: DateTime(2026, 12, 31, 12));

    final entry = _due(_december(session)).single;
    expect(entry.start, DateTime(2026, 12, 31));
    expect(entry.meta, '1 笔 · 约定 12.31');
  });

  test('挂了分期计划的欠条只占一条，期次进摘要', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    await PlanningUseCase(session: session).createRecurring(
      kind: PlanKind.receivable,
      title: 'minimax',
      amountCents: 4800,
      firstDueAt: DateTime(2026, 12, 20),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      endDate: DateTime(2027, 2, 20),
      advanceId: borrowId,
    );

    final entries = _due(_december(session));
    expect(entries, hasLength(1));
    expect(entries.single.amountCents, 4800);
    expect(entries.single.meta, '1 笔 · 下一期 12.20');
  });

  test('一次性归还计划不单独占一条', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.receivable,
      title: 'minimax',
      amountCents: 4800,
      expectedAt: DateTime(2026, 12, 20),
      advanceId: borrowId,
    );

    final entries = _due(_december(session));
    expect(entries, hasLength(1));
    expect(entries.single.source, isA<BorrowGroupEntrySource>());
  });

  test('账户间欠条两侧相抵，不进待收待还', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 100000,
      flow: FlowKind.transfer,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 16, 12),
      transferFromAccountHint: '零钱',
      transferToAccountHint: '银行卡',
      transferAmountCents: 100000,
      transferNeedsRepay: true,
    );

    expect(session.view.borrows, isNotEmpty);
    expect(_due(_december(session)), isEmpty);
  });

  test('收回之后不再出现在待收待还', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    expect(_due(_december(session)), hasLength(1));

    await AdvanceUseCase(session: session).settle(
      borrowId: borrowId,
      amountCents: 4800,
    );

    expect(_due(_december(session)), isEmpty);
  });

  test('计划合计与未结对不上时给出提示', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    await PlanningUseCase(session: session).createRecurring(
      kind: PlanKind.receivable,
      title: 'minimax',
      amountCents: 3000,
      firstDueAt: DateTime(2026, 12, 20),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      endDate: DateTime(2027, 1, 20),
      advanceId: borrowId,
    );

    final entry = _due(_december(session)).single;
    final source = entry.source as BorrowGroupEntrySource;
    final summary = source.summaryOf(borrowId);
    expect(summary, isNotNull);
    expect(summary!.inconsistent, isTrue);
  });

  testWidgets('规划页按对象聚合成一行，点开是明细，点明细进对象详情页', (
    tester,
  ) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    usePhoneHeight(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlanningOverviewPage(session: session)),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byKey(
      const ValueKey('planning-entry:borrow-group:recv|minimax'),
    );
    for (var attempt = 0; attempt < 12 && row.evaluate().isEmpty; attempt++) {
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -280),
      );
      await tester.pumpAndSettle();
    }
    expect(row, findsOneWidget);

    final detail = find.byKey(ValueKey('borrow-detail-$borrowId'));
    expect(detail, findsNothing);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(detail, findsOneWidget);
    expect(find.text('没有具体的结清时间'), findsOneWidget);

    await tester.tap(detail);
    await tester.pumpAndSettle();
    expect(find.byType(PartyDetailPage), findsOneWidget);
  });
}
