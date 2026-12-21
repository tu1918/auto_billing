// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/planning/planning_ledger.dart';

import '../support/planning_test_support.dart';

PlanningLedger _december(LedgerSession session) => buildPlanningLedger(
  session: session,
  period: ReportPeriod.covering(
    DateTime(2026, 12, 16),
    ReportPeriodUnit.month,
  ),
);

// 往来对象的净头寸色带也是待收待还标签；这个文件只关心伴生计划。
List<PlanningEntry> _due(PlanningLedger ledger) => [
  for (final entry in ledger.entries)
    if (entry.tag == PlanningEntryTag.due &&
        entry.source is! PartyDebtEntrySource)
      entry,
];

String? _companionNode(LedgerSession session) {
  for (final policy in session.planSemantics.all) {
    if (policy.usage == PlanUsage.due) return policy.nodeId;
  }
  return null;
}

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

void main() {
  test('标记为待收的流水生成一条伴生收入计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 4800);

    final entry = _due(_december(session)).single;
    expect(entry.title, '待收 · minimax');
    expect(entry.inflow, isTrue);
    expect(entry.amountCents, 4800);
    expect(entry.start, DateTime(2026, 12, 16));
    expect(entry.source, isA<FlowEntrySource>());
  });

  test('每笔各占一条：计划层不按对象聚合', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, amountCents: 4800);
    await _advance(session, amountCents: 2000, at: DateTime(2026, 12, 16, 16));

    expect(
      _due(_december(session)).map((entry) => entry.amountCents),
      [4800, 2000],
    );
  });

  test('约定归还日的伴生计划落在那一天', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await _advance(session, dueAt: DateTime(2026, 12, 31, 12));

    expect(_due(_december(session)).single.start, DateTime(2026, 12, 31));
  });

  test('标记为待还的流水生成一条伴生支出计划', () async {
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

    final entry = _due(_december(session)).single;
    expect(entry.title, '待还 · 小李');
    expect(entry.inflow, isFalse);
    expect(entry.start, DateTime(2026, 12, 20));
  });

  test('账户间欠条是账户层事实，不生成伴生计划', () async {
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

  test('旧的归还期次属于不符合转换条件的旧记录，不再出现在待收待还', () async {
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

    // 只有标记流水时生成的那一条伴生计划。
    expect(_due(_december(session)), hasLength(1));
    expect(_due(_december(session)).single.title, '待收 · minimax');
  });

  test('收回关联真实流水时伴生计划跟着结算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 4800,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 20, 9),
      description: '报销到账',
    );
    final nodeId = _companionNode(session)!;

    await AdvanceUseCase(session: session).settle(
      borrowId: borrowId,
      amountCents: 4800,
      txnId: session.view.txnsOf().last.id,
    );

    expect(session.planFunding.actualReceivedByNode(nodeId), 4800);
    expect(_due(_december(session)).single.status, PlanningEntryStatus.completed);
  });

  test('结束垫付时伴生计划封存，不再是待发生的计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    final nodeId = _companionNode(session)!;

    await AdvanceUseCase(session: session).close(borrowId);

    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds,
      contains(nodeId),
    );
    expect(_due(_december(session)), isEmpty);
  });

  test('计划状态不读欠条余额：欠条单独变化不影响伴生计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final borrowId = await _advance(session);
    final nodeId = _companionNode(session)!;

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
    expect(_due(_december(session)).single.status, PlanningEntryStatus.active);
  });
}
