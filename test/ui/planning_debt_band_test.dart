// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/planning/planning_ledger.dart';
import 'package:flowledger/ui/widgets/planning_cashflow_calendar.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

DateTime _day(int year, int month, int day, [int hour = 0]) =>
    DateTime(year, month, day, hour);

PlanningLedger _decemberLedger(dynamic session) => buildPlanningLedger(
  session: session,
  period: ReportPeriod.covering(DateTime(2026, 12, 16), ReportPeriodUnit.month),
);

PlanningEntry _partyEntry(PlanningLedger ledger, String name) =>
    ledger.entries.firstWhere((entry) => entry.id == 'party-debt:$name');

void main() {
  test('往来对象色带从发生画到预计结清，金额变化当天切断', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '甲公司',
      amountCents: 10000,
      borrowedAt: _day(2026, 12, 1),
      dueAt: _day(2026, 12, 20),
    );
    final txnId = await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 4000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: _day(2026, 12, 10, 9),
      description: '部分收回',
    );
    await AdvanceUseCase(session: session)
        .settle(borrowId: borrowId, amountCents: 4000, txnId: 'manual:$txnId');

    final entry = _partyEntry(_decemberLedger(session), '甲公司');
    expect(entry.start, _day(2026, 12, 1));
    expect(entry.end, _day(2026, 12, 20));
    expect(entry.segments, hasLength(2));
    expect(entry.segments.first.start, _day(2026, 12, 1));
    expect(entry.segments.first.end, _day(2026, 12, 9));
    expect(entry.segments.first.amountCents, 10000);
    expect(entry.segments.last.start, _day(2026, 12, 10));
    expect(entry.segments.last.end, _day(2026, 12, 20));
    expect(entry.segments.last.amountCents, 6000);
    expect(entry.amountOn(_day(2026, 12, 9)), 10000);
    expect(entry.amountOn(_day(2026, 12, 10)), 6000);
  });

  test('没有约定结清日的欠条是长期影响，色带不封口', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await AdvanceUseCase(session: session).createPayable(
      externalParty: '老李',
      amountCents: 5000,
      borrowedAt: _day(2026, 12, 5),
    );
    final entry = _partyEntry(_decemberLedger(session), '老李');
    expect(entry.start, _day(2026, 12, 5));
    expect(entry.end, isNull);
    expect(entry.inflow, isFalse);
    expect(entry.segments.single.end, isNull);
  });

  test('两清后色带止于结清日并转灰归档', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '乙公司',
      amountCents: 8000,
      borrowedAt: _day(2026, 12, 2),
      dueAt: _day(2026, 12, 30),
    );
    final txnId = await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 8000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: _day(2026, 12, 12, 9),
      description: '全额收回',
    );
    await AdvanceUseCase(session: session)
        .settle(borrowId: borrowId, amountCents: 8000, txnId: 'manual:$txnId');

    final entry = _partyEntry(_decemberLedger(session), '乙公司');
    expect(entry.archived, isTrue);
    expect(entry.status, PlanningEntryStatus.completed);
    // 结清当天仍算影响范围：色带含 12 月 12 日。
    expect(entry.end, _day(2026, 12, 12));
    expect(entry.segments.single.amountCents, 8000);
  });

  testWidgets('多日视图里金额变化当天色带切断成两段', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '甲公司',
      amountCents: 10000,
      borrowedAt: _day(2026, 12, 1),
      dueAt: _day(2026, 12, 20),
    );
    final txnId = await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 4000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: _day(2026, 12, 10, 9),
      description: '部分收回',
    );
    await AdvanceUseCase(session: session)
        .settle(borrowId: borrowId, amountCents: 4000, txnId: 'manual:$txnId');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanningCashflowCalendar(
            ledger: _decemberLedger(session),
            month: DateTime(2026, 12),
            today: DateTime(2026, 12, 16),
            onEntryTap: (_) {},
            initialView: PlanningCalendarView.multiDay,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('planning-bar:party-debt:甲公司')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('planning-bar:party-debt:甲公司:1')),
      findsOneWidget,
    );
  });

  test('未绑定流水的收回也按实际结清日收起色带', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '乙公司',
      amountCents: 8000,
      borrowedAt: _day(2026, 12, 2),
      dueAt: _day(2026, 12, 30),
    );
    await AdvanceUseCase(session: session)
        .settle(borrowId: borrowId, amountCents: 8000);

    final entry = _partyEntry(_decemberLedger(session), '乙公司');
    expect(entry.archived, isTrue);
    expect(entry.status, PlanningEntryStatus.completed);
    expect(entry.end, _day(2026, 12, 16));
    expect(entry.segments.single.amountCents, 8000);
  });

  test('未绑定流水的部分收回按结算日把色带金额切低', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '甲公司',
      amountCents: 10000,
      borrowedAt: _day(2026, 12, 1),
      dueAt: _day(2026, 12, 20),
    );
    await AdvanceUseCase(session: session)
        .settle(borrowId: borrowId, amountCents: 4000);

    final entry = _partyEntry(_decemberLedger(session), '甲公司');
    expect(entry.archived, isFalse);
    expect(entry.segments, hasLength(2));
    expect(entry.segments.first.end, _day(2026, 12, 15));
    expect(entry.segments.first.amountCents, 10000);
    expect(entry.segments.last.start, _day(2026, 12, 16));
    expect(entry.segments.last.amountCents, 6000);
  });
}
