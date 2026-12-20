import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advance_match.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/advance_match.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

TxnDraft draft({
  required DateTime at,
  required int amount,
  required Direction direction,
  required String account,
  required int row,
  String counterparty = '',
  String description = '',
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
);

List<Op> advanceOps({int incomingCents = 10000}) => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      draft(
        at: DateTime(2026, 11, 1, 12),
        amount: 10000,
        direction: Direction.outflow,
        account: '零钱',
        counterparty: '某酒店',
        description: '差旅住宿',
        row: 1,
      ),
    ],
    issues: const [],
  ),
  Borrowed(
    id: 'adv',
    deviceId: 'dev',
    recordedAt: t0,
    fromAccountId: 'acct:零钱',
    toAccountId: null,
    amountCents: 10000,
    borrowedAt: DateTime(2026, 11, 1, 12),
    dueAt: DateTime(2026, 12, 1),
    reason: '差旅报销',
    advanceKind: AdvanceKind.reimbursement,
    originTxnId: 'txn:r1:1',
    externalParty: '示例公司',
  ),
  TxnAdded(
    id: 'in',
    deviceId: 'dev',
    recordedAt: t0,
    accountHint: '零钱',
    occurredAt: DateTime(2026, 11, 20, 12),
    amountCents: incomingCents,
    direction: Direction.inflow,
    flow: FlowKind.income,
    counterparty: '示例公司',
    description: '报销到账',
  ),
];

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  test('AM-01 金额一致与对方命中给出高可信候选', () {
    final view = derive(fold(advanceOps()));
    final candidates = matchAdvances(view);
    expect(candidates, hasLength(1));
    final candidate = candidates.single;
    expect(candidate.borrowId, 'adv');
    expect(candidate.txnId, 'manual:in');
    expect(candidate.settleCents, 10000);
    expect(candidate.surplusCents, 0);
    expect(candidate.score, 4);
  });

  test('AM-02 收回大于垫付时保留溢余', () {
    final view = derive(fold(advanceOps(incomingCents: 12000)));
    final candidates = matchAdvances(view);
    expect(candidates, hasLength(1));
    expect(candidates.single.settleCents, 10000);
    expect(candidates.single.surplusCents, 2000);
    expect(candidates.single.score, 3);
  });

  test('AM-03 部分收回只在对方命中时给出候选', () {
    final view = derive(fold(advanceOps(incomingCents: 6000)));
    final candidates = matchAdvances(view);
    expect(candidates, hasLength(1));
    expect(candidates.single.settleCents, 6000);
    expect(candidates.single.score, 2);

    final unnamed = derive(
      fold([
        ...advanceOps(incomingCents: 6000).take(2),
        TxnAdded(
          id: 'in',
          deviceId: 'dev',
          recordedAt: t0,
          accountHint: '零钱',
          occurredAt: DateTime(2026, 11, 20, 12),
          amountCents: 6000,
          direction: Direction.inflow,
          flow: FlowKind.income,
          counterparty: '陌生账户',
          description: '转入',
        ),
      ]),
    );
    expect(matchAdvances(unnamed), isEmpty);
  });

  test('AM-04 超出时间窗或内部垫付不参与匹配', () {
    final late = derive(
      fold([
        ...advanceOps().take(2),
        TxnAdded(
          id: 'in',
          deviceId: 'dev',
          recordedAt: t0,
          accountHint: '零钱',
          occurredAt: DateTime(2027, 4, 1, 12),
          amountCents: 10000,
          direction: Direction.inflow,
          flow: FlowKind.income,
          counterparty: '示例公司',
          description: '报销到账',
        ),
      ]),
    );
    expect(matchAdvances(late), isEmpty);

    final internal = derive(
      fold([
        ...advanceOps().take(2),
        Borrowed(
          id: 'adv2',
          deviceId: 'dev',
          recordedAt: t0,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:招商银行储蓄卡',
          amountCents: 5000,
          borrowedAt: DateTime(2026, 11, 1),
          reason: '挪钱',
          advanceKind: AdvanceKind.internalTransfer,
        ),
      ]),
    );
    expect(
      matchAdvances(internal).where((item) => item.borrowId == 'adv2'),
      isEmpty,
    );
  });

  test('AM-05 自动匹配结清垫付，收回本身不算收入', () async {
    final session = await sessionWith(advanceOps());
    final report = await AdvanceMatchUseCase(session: session)();
    expect(report.matched, 1);
    final borrow = session.view.advances.single;
    expect(borrow.isSettled, isTrue);
    final settlement = session.view.txnsOf().firstWhere(
      (txn) => txn.advanceRole == AdvanceRole.settlement,
    );
    expect(settlement.advanceSettledCents, 10000);
    expect(settlement.countsAsIncome, isFalse);
    final november = DateTime(2026, 11);
    expect(session.view.incomeCents(november), 0);
    expect(session.view.expenseCents(november), 0);
  });

  test('AM-07 跨月收回把原始支出退回原月份', () async {
    final session = await sessionWith([
      Parsed(
        id: 'po',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 10, 20, 12),
        rawId: 'ro',
        parserVersion: 1,
        drafts: [
          draft(
            at: DateTime(2026, 10, 20, 12),
            amount: 10000,
            direction: Direction.outflow,
            account: '零钱',
            counterparty: '某酒店',
            description: '差旅住宿',
            row: 1,
          ),
        ],
        issues: const [],
      ),
      Borrowed(
        id: 'adv',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 10, 20, 12),
        fromAccountId: 'acct:零钱',
        toAccountId: null,
        amountCents: 10000,
        borrowedAt: DateTime(2026, 10, 20, 12),
        dueAt: DateTime(2026, 11, 20),
        reason: '差旅报销',
        advanceKind: AdvanceKind.reimbursement,
        originTxnId: 'txn:ro:1',
        externalParty: '示例公司',
      ),
      TxnAdded(
        id: 'in',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 5, 12),
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 5, 12),
        amountCents: 10000,
        direction: Direction.inflow,
        flow: FlowKind.income,
        counterparty: '示例公司',
        description: '报销到账',
      ),
    ]);
    final report = await AdvanceMatchUseCase(session: session)();
    expect(report.matched, 1);
    expect(session.view.expenseCents(DateTime(2026, 10)), 0);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
  });

  test('AM-06 溢余部分计入收入', () async {
    final session = await sessionWith(advanceOps(incomingCents: 12000));
    final report = await AdvanceMatchUseCase(session: session)();
    expect(report.matched, 1);
    final settlement = session.view.txnsOf().firstWhere(
      (txn) => txn.advanceRole == AdvanceRole.settlement,
    );
    expect(settlement.countedIncomeCents, 2000);
    expect(settlement.countsAsIncome, isTrue);
    expect(session.view.incomeCents(DateTime(2026, 11)), 2000);
    expect(session.view.expenseCents(DateTime(2026, 11)), 0);
  });
}
