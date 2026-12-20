import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive_plan_day_reminders.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/planning_view.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';

DateTime day(int value) => DateTime(2026, 12, value);
final DateTime now = day(20);
final DateTime tomorrow = day(21);

PlanDayBeforeReminders derive({
  List<FutureFlow> flows = const [],
  List<SmartRepaymentOccurrence> occurrences = const [],
  List<Borrow> borrows = const [],
  List<PlanSummary> plans = const [],
  List<PlanBudgetNode> nodes = const [],
  Set<String> activeNodes = const {'node-start'},
  DateTime? forDay,
}) {
  return derivePlanDayBeforeReminders(
    planning: PlanningView(rules: [], flows: flows),
    smartRepaymentPlans: SmartRepaymentPlanView(occurrences: occurrences),
    planView: PlanView(summaries: plans, allSummaries: plans),
    planBudget: PlanBudgetView(nodes: nodes),
    activePlanNodeIds: activeNodes,
    borrows: borrows,
    now: now,
    forDay: forDay ?? tomorrow,
  );
}

PlannedFlowSpec flowSpec(
  String id, {
  PlanKind kind = PlanKind.expense,
  String? ruleId,
  String? advanceId,
  DateTime? at,
}) => PlannedFlowSpec(
  id: id,
  kind: kind,
  title: id,
  amount: AmountPolicy.fixed(1000),
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
  advanceId: advanceId,
  expectedAt: at ?? tomorrow,
  sourceRuleId: ruleId,
);

PlanSummary planSummary(String id, {DateTime? startAt, bool paused = false}) {
  final plan = Plan(
    id: id,
    spec: PlanSpec(
      title: id,
      startAt: startAt ?? tomorrow,
      targetCents: 2000,
      targetDirection: PlanTargetDirection.outflow,
    ),
    paused: paused,
  );
  return PlanSummary(
    plan: plan,
    phase: plan.phaseAt(now),
    settled: const PlanSettledTotals(),
    openInCents: 0,
    openOutCents: 2000,
    openExpenseCents: 2000,
    openIncomeCents: 0,
    openTransferCents: 0,
    openRepaymentCents: 0,
    collectedExpenseCents: 0,
    openDirectFlowIds: const [],
    openRuleIds: const [],
    hidden: false,
  );
}

void main() {
  test('智能还款计划在还款日前一天提醒，已结清不提醒', () {
    final result = derive(
      occurrences: [
        SmartRepaymentOccurrence(
          id: 'credit-card:2026-12',
          profileId: 'repayment:credit-card',
          accountId: 'acct:信用卡',
          title: '信用卡',
          direction: SmartRepaymentDirection.payable,
          statementDate: day(10),
          dueDate: tomorrow,
          totalCents: 3000,
          paidCents: 1000,
          chargeTxnIds: const ['txn-1'],
          state: SmartRepaymentOccurrenceState.frozen,
        ),
        SmartRepaymentOccurrence(
          id: 'credit-card:settled',
          profileId: 'repayment:credit-card',
          accountId: 'acct:信用卡',
          title: '信用卡',
          direction: SmartRepaymentDirection.payable,
          statementDate: day(11),
          dueDate: tomorrow,
          totalCents: 1000,
          paidCents: 1000,
          chargeTxnIds: const ['txn-2'],
          state: SmartRepaymentOccurrenceState.frozen,
        ),
      ],
    );

    expect(result.summaryText, '明天：还款计划 1');
    expect(result.items.single.id, 'smart-repayment:credit-card:2026-12');
    expect(result.items.single.kind, PlanDayReminderKind.repaymentPlan);
    expect(result.items.single.amountCents, 2000);
  });

  test('周期支出、一次性支出和挂分期计划的待还分别提醒', () {
    final result = derive(
      flows: [
        FutureFlow(
          spec: flowSpec('cycle', ruleId: 'rule-1'),
          state: FutureFlowState.planned,
        ),
        FutureFlow(
          spec: flowSpec('one-off'),
          state: FutureFlowState.planned,
        ),
        FutureFlow(
          spec: flowSpec(
            'repayment',
            kind: PlanKind.payable,
            advanceId: 'borrow-1',
          ),
          state: FutureFlowState.planned,
        ),
      ],
    );

    expect(result.countOf(PlanDayReminderKind.recurringExpense), 1);
    expect(result.countOf(PlanDayReminderKind.spendingPlan), 1);
    expect(result.countOf(PlanDayReminderKind.repaymentPlan), 1);
    expect(result.summaryText, '明天：还款计划 1、周期支出 1、支出计划 1');
  });

  test('没挂分期但填了到期日的待还欠条按到期日提醒', () {
    final result = derive(
      borrows: [
        Borrow(
          id: 'borrow-1',
          fromAccountId: null,
          toAccountId: null,
          amountCents: 2500,
          borrowedAt: day(10),
          dueAt: tomorrow,
          reason: '朋友借我',
          repaidCents: 500,
          advanceKind: AdvanceKind.debt,
        ),
      ],
    );

    expect(result.summaryText, '明天：待还 1');
    expect(result.items.single.kind, PlanDayReminderKind.datedPayable);
    expect(result.items.single.amountCents, 2000);
  });

  test('支出计划首日提醒，暂停或关闭的节点不提醒', () {
    final result = derive(
      plans: [
        planSummary('spending-plan'),
        planSummary('paused-plan', paused: true),
        planSummary('other-day', startAt: day(22)),
      ],
      nodes: [
        PlanBudgetNode(
          id: 'node-start',
          title: '旅行预算',
          direction: PlanBudgetDirection.outflow,
          amountCents: 4000,
          period: PlanBudgetPeriod(start: tomorrow),
        ),
        PlanBudgetNode(
          id: 'node-closed',
          title: '已关闭',
          direction: PlanBudgetDirection.outflow,
          amountCents: 4000,
          period: PlanBudgetPeriod(start: tomorrow),
        ),
      ],
      activeNodes: const {'node-start'},
    );

    expect(
      result.items.map((item) => item.id),
      unorderedEquals(['plan-start:spending-plan', 'plan-node-start:node-start']),
    );
    expect(result.summaryText, '明天：支出计划 2');
  });

  test('非明天的期次与已关闭计划不进入提醒', () {
    final result = derive(
      flows: [
        FutureFlow(
          spec: flowSpec('later', at: day(22)),
          state: FutureFlowState.planned,
        ),
        FutureFlow(
          spec: flowSpec('settled', at: tomorrow),
          state: FutureFlowState.settled,
        ),
      ],
      nodes: [
        PlanBudgetNode(
          id: 'closed-node',
          title: '关闭',
          direction: PlanBudgetDirection.outflow,
          amountCents: 1000,
          period: PlanBudgetPeriod(start: tomorrow),
        ),
      ],
      activeNodes: const <String>{},
    );

    expect(result.isEmpty, isTrue);
    expect(result.summaryText, '明天：');
  });
}
