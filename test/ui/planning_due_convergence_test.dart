// ignore_for_file: deprecated_member_use
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/adapters/party_schedule_plan_adapter.dart';
import 'package:flowledger/ui/planning/planning_ledger.dart';

import '../support/planning_test_support.dart';

PlanningLedger _december(LedgerSession session) => buildPlanningLedger(
  session: session,
  period: ReportPeriod.covering(
    DateTime(2026, 12, 16),
    ReportPeriodUnit.month,
  ),
);

// 往来对象的净头寸色带也是待收待还标签；这个文件只看对象排期生成的计划。
List<PlanningEntry> _due(PlanningLedger ledger) => [
  for (final entry in ledger.entries)
    if (entry.tag == PlanningEntryTag.due &&
        entry.source is! PartyDebtEntrySource)
      entry,
];

/// 对象名下的到期排期期次（`PlanUsage.due`）。
List<PlanBudgetNode> _scheduleNodes(LedgerSession session) => [
  for (final node in session.planBudgetView.nodes)
    if (session.planSemantics.of(node.id)?.usage == PlanUsage.due) node,
];

String _partyId(LedgerSession session, String name) =>
    session.view.parties.byName(name)!.id;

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
  final txn = session.view.txnsOf().last;
  await AdvanceUseCase(session: session).markReimbursable(
    txnId: txn.id,
    externalParty: party,
    dueAt: dueAt,
  );
  return session.view.borrows.last.id;
}

Future<String> _income(
  LedgerSession session, {
  int amountCents = 4800,
  DateTime? at,
}) async {
  await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: amountCents,
    flow: FlowKind.income,
    direction: Direction.inflow,
    occurredAt: at ?? DateTime(2026, 12, 20, 9),
    description: '报销到账',
  );
  return session.view.txnsOf().last.id;
}

void main() {
  test('标记为待收的流水只记在对象名下，不生成计划节点', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 4800);

    expect(session.planBudgetView.nodes, isEmpty);
    expect(session.planSemantics.all, isEmpty);
    expect(_due(_december(session)), isEmpty);
    expect(session.view.borrows.single.outstandingCents, 4800);
    expect(session.view.parties.byName('minimax'), isNotNull);
  });

  test('标记为待还的流水也不生成计划节点', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 16, 10),
      description: '借入',
    );
    await AdvanceUseCase(session: session).markPayable(
      txnId: session.view.txnsOf().last.id,
      externalParty: '小李',
      dueAt: DateTime(2026, 12, 20),
    );

    expect(session.planBudgetView.nodes, isEmpty);
    expect(_due(_december(session)), isEmpty);
    expect(session.view.borrows.single.isPayable, isTrue);
  });

  test('账户间欠条是账户层事实，不生成计划', () async {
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
    expect(session.planBudgetView.nodes, isEmpty);
  });

  test('一次性排期：有日期才生成一条待收计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 4800);

    final nodeId = await createPartySchedule(
      session: session,
      partyId: _partyId(session, 'minimax'),
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 4800,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    );

    expect(nodeId, isNotNull);
    final node = session.planBudgetView.byId(nodeId!)!;
    expect(node.title, '待收 · minimax');
    expect(node.direction, PlanBudgetDirection.inflow);
    expect(node.period.start, DateTime(2026, 12, 20));
    expect(node.period.end, DateTime(2026, 12, 20));
    final policy = session.planSemantics.of(node.id)!;
    expect(policy.usage, PlanUsage.due);
    expect(policy.counterpartyId, _partyId(session, 'minimax'));

    final entry = _due(_december(session)).single;
    expect(entry.title, '待收 · minimax');
    expect(entry.amountCents, 4800);
    expect(entry.start, DateTime(2026, 12, 20));
  });

  test('没有开始日就是未排期：不写任何计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 4800);

    final nodeId = await createPartySchedule(
      session: session,
      partyId: _partyId(session, 'minimax'),
      receivable: true,
      draft: const PartyScheduleDraft(
        amountCents: 4800,
        start: null,
        frequency: PartyScheduleFrequency.once,
      ),
    );

    expect(nodeId, isNull);
    expect(session.planBudgetView.nodes, isEmpty);
    expect(session.planRecurrences.current, isEmpty);
  });

  test('每月排期由对象规则生成 due 期次', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 130000);

    final ruleId = await createPartySchedule(
      session: session,
      partyId: _partyId(session, 'minimax'),
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 10000,
        start: DateTime(2026, 12, 16),
        frequency: PartyScheduleFrequency.monthly,
        occurrences: 13,
      ),
    );

    expect(ruleId, isNotNull);
    final rule = session.planRecurrences.byId(ruleId!)!;
    expect(rule.defaults.usage, PlanUsage.due);
    expect(rule.defaults.counterpartyId, _partyId(session, 'minimax'));
    expect(rule.maxOccurrences, 13);
    expect(rule.title, '待收 · minimax');

    final occurrence = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrence, hasLength(1));
    final node = session.planBudgetView.byId(occurrence.single.nodeId)!;
    expect(node.period.start, DateTime(2026, 12, 16));
    expect(node.amountCents, 10000);
    expect(session.planSemantics.of(node.id)?.usage, PlanUsage.due);
    expect(_due(_december(session)), hasLength(1));
  });

  test('收回关联真实流水时按对象排期期次结算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session, amountCents: 4800);
    final nodeId = (await createPartySchedule(
      session: session,
      partyId: _partyId(session, 'minimax'),
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 4800,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    ))!;
    final txnId = await _income(session, amountCents: 4800);

    await AdvanceUseCase(session: session).settle(
      borrowId: borrowId,
      amountCents: 4800,
      txnId: txnId,
    );

    expect(session.planFunding.actualReceivedByNode(nodeId), 4800);
    expect(_due(_december(session)).single.status, PlanningEntryStatus.completed);
  });

  test('对象没有排期时收回只动账户层', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session, amountCents: 4800);
    final txnId = await _income(session, amountCents: 4800);

    await AdvanceUseCase(session: session).settle(
      borrowId: borrowId,
      amountCents: 4800,
      txnId: txnId,
    );

    expect(session.view.borrows.single.outstandingCents, 0);
    expect(session.planBudgetView.nodes, isEmpty);
  });

  test('结束垫付不碰计划层，排期由对象规则自己管', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session, amountCents: 4800);
    final nodeId = (await createPartySchedule(
      session: session,
      partyId: _partyId(session, 'minimax'),
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 4800,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    ))!;

    await AdvanceUseCase(session: session).close(borrowId);

    expect(session.view.borrows.single.outstandingCents, 0);
    expect(session.planBudgetLifecycleOn(session.now).closedNodeIds,
        isNot(contains(nodeId)));
    expect(_scheduleNodes(session), hasLength(1));
  });

  test('计划状态不读欠条余额：欠条单独变化不影响排期', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session, amountCents: 4800);
    final nodeId = (await createPartySchedule(
      session: session,
      partyId: _partyId(session, 'minimax'),
      receivable: true,
      draft: PartyScheduleDraft(
        amountCents: 4800,
        start: DateTime(2026, 12, 20),
        frequency: PartyScheduleFrequency.once,
      ),
    ))!;

    // 直接在账户层记一笔收回，不经过计划层的编排。
    await session.run((tx) async {
      tx.append(
        (opId, now) => BorrowRepaid(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          borrowId: borrowId,
          amountCents: 4800,
          settledAt: now,
        ),
      );
    });

    expect(session.view.borrows.single.outstandingCents, 0);
    expect(session.planFunding.actualReceivedByNode(nodeId), 0);
    expect(_due(_december(session)), hasLength(1));
    expect(_due(_december(session)).single.status, PlanningEntryStatus.upcoming);
  });
}
