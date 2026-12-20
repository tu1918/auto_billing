// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/planning/planning_ledger.dart';
import 'package:flowledger/ui/widgets/planning_cashflow_calendar.dart';

import '../support/planning_test_support.dart';

void main() {
  test('统一计划视图合并预算、收支、周期和目标，并给出每日净额', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 12, 1),
      dailyPaceCents: 5000,
    );
    final add = AddTxnUseCase(session: session);
    await add(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 19),
      description: '聚餐',
    );
    await add(
      accountHint: '零钱',
      amountCents: 1800,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 16, 8),
      description: '早餐',
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.income,
      title: '兼职结算',
      amountCents: 320000,
      expectedAt: DateTime(2026, 12, 22),
    );
    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '备用金',
        endAt: DateTime(2027, 6, 30),
        targetCents: 1000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 320000,
    );
    await PlanRecurrenceUseCase(session: session).create(
      CreatePlanRecurrence(
        title: '房贷月供',
        direction: PlanBudgetDirection.outflow,
        amountCents: 420000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 20),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    // 列表与日历只渲染期次节点、不渲染规则：读区间之前先按需物化。
    await PlanRecurrenceUseCase(session: session)
        .materializeAllThrough(DateTime(2027, 1, 1));

    final ledger = buildPlanningLedger(
      session: session,
      period: ReportPeriod.covering(
        DateTime(2026, 12, 16),
        ReportPeriodUnit.month,
      ),
    );

    expect(
      ledger.entries.map((entry) => entry.tag).toSet(),
      containsAll([
        PlanningEntryTag.budget,
        PlanningEntryTag.income,
        PlanningEntryTag.recurring,
      ]),
    );
    // 时间内的规则由期次代表，不再重复成条；时间外规则见下一条用例。
    expect(
      ledger.entries.where((entry) => entry.id.startsWith('rule:')),
      isEmpty,
    );
    final occurrence = ledger.entries.firstWhere(
      (entry) => entry.title == '房贷月供',
    );
    expect(occurrence.tag, PlanningEntryTag.recurring);
    expect(occurrence.start, DateTime(2026, 12, 20));
    expect(occurrence.amountCents, 420000);

    final budget = ledger.entries.firstWhere(
      (entry) => entry.tag == PlanningEntryTag.budget,
    );
    expect(budget.start, DateTime(2026, 12, 1));
    expect(budget.end, DateTime(2026, 12, 31));
    expect(budget.plainAmount, isTrue);

    final goal = ledger.entries.firstWhere((entry) => entry.title == '备用金');
    expect(goal.start, DateTime(2026, 12, 16));
    expect(goal.end, DateTime(2027, 6, 30));

    final over = ledger.days[DateTime(2026, 12, 15)]!;
    expect(over.netCents, -56000);
    expect(over.status, PlanningDayStatus.over);
    expect(over.overCents, 51000);

    final today = ledger.days[DateTime(2026, 12, 16)]!;
    expect(today.netCents, -1800);
    expect(today.status, PlanningDayStatus.under);
    expect(today.remainingCents, 3200);

    final seeds = ledger.entries
        .map((entry) => ledger.colorSeeds[entry.id])
        .toList();
    expect(seeds.toSet(), hasLength(ledger.entries.length));
    final colors = [
      for (final seed in seeds)
        PlanningPalette.colorFor(seed!, Brightness.light).toARGB32(),
    ];
    expect(colors.toSet(), hasLength(colors.length));
  });

  test('时间外的周期计划回到统一周期列表，不再单独做规则列表', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await PlanRecurrenceUseCase(session: session).create(
      CreatePlanRecurrence(
        title: '明年房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2027, 1, 10),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );

    final ledger = buildPlanningLedger(
      session: session,
      period: ReportPeriod.covering(
        DateTime(2026, 12, 16),
        ReportPeriodUnit.month,
      ),
    );

    final ruleEntry = ledger.entries.firstWhere(
      (entry) => entry.source is RecurrenceRuleEntrySource,
    );
    expect(ruleEntry.id, startsWith('rule:'));
    expect(ruleEntry.tag, PlanningEntryTag.recurring);
    expect(ruleEntry.title, '明年房租');
    expect(ruleEntry.start, DateTime(2027, 1, 10));
    expect(ruleEntry.meta, contains('时间外'));
  });

  test('已完成的计划归档，不占统一列表主区', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final planning = PlanningUseCase(session: session);
    final doneId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '已结清',
      amountCents: 12000,
      expectedAt: DateTime(2026, 12, 10),
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '还没发生',
      amountCents: 8000,
      expectedAt: DateTime(2026, 12, 20),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 12000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10, 9),
      description: '已结清',
    );
    await planning.linkSettlement(
      futureFlowId: doneId,
      txnId: session.view.txnsOf().last.id,
      amountCents: 12000,
    );

    final ledger = buildPlanningLedger(
      session: session,
      period: ReportPeriod.covering(
        DateTime(2026, 12, 16),
        ReportPeriodUnit.month,
      ),
    );
    expect(
      ledger.activeEntries.map((entry) => entry.title),
      contains('还没发生'),
    );
    expect(
      ledger.activeEntries.map((entry) => entry.title),
      isNot(contains('已结清')),
    );
    expect(
      ledger.archivedEntries.map((entry) => entry.title),
      contains('已结清'),
    );
  });

  test('过期未结清的计划带时间标签并留在主区', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '逾期',
      amountCents: 8000,
      expectedAt: DateTime(2026, 12, 11),
    );

    final ledger = buildPlanningLedger(
      session: session,
      period: ReportPeriod.covering(
        DateTime(2026, 12, 16),
        ReportPeriodUnit.month,
      ),
    );
    final entry = ledger.activeEntries.firstWhere(
      (item) => item.title == '逾期',
    );
    expect(entry.status, PlanningEntryStatus.unfinished);
    expect(entry.archived, isFalse);
    expect(entry.meta, contains('应于 12.11'));
    expect(entry.meta, contains('逾期 5 天'));
  });

  testWidgets('日历把跨日计划画成同一条色带，并在当天首行显示超额', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 12, 1),
      dailyPaceCents: 5000,
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 56000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 19),
      description: '聚餐',
    );
    final flowId = await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '旅行支出',
      amountCents: 120000,
      expectedFrom: DateTime(2026, 12, 18),
      expectedTo: DateTime(2026, 12, 24),
    );
    final ledger = buildPlanningLedger(
      session: session,
      period: ReportPeriod.covering(
        DateTime(2026, 12, 16),
        ReportPeriodUnit.month,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlanningCashflowCalendar(
              ledger: ledger,
              month: DateTime(2026, 12),
              today: session.now,
              onEntryTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('planning-day:2026-12-15')),
        matching: find.textContaining('超额'),
      ),
      findsOneWidget,
    );
    final bar = find.byKey(ValueKey('planning-bar:flow:$flowId'));
    expect(bar, findsOneWidget);
    expect(tester.getSize(bar).width, greaterThan(64));
  });
}
