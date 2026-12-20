import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 18, 12);

final class MutableClock implements Clock {
  MutableClock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<(LedgerSession, MutableClock)> sessionWithCash() async {
  final clock = MutableClock(t0);
  final session = LedgerSession(
    store: MemoryStore(),
    clock: clock,
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:零钱',
    name: '零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 100000,
  );
  return (session, clock);
}

void main() {
  test('手动借出：账户余额减少，待收增加，收回后余额恢复且不算收入', () async {
    final (session, clock) = await sessionWithCash();
    final advances = AdvanceUseCase(session: session);
    clock.value = t0.add(const Duration(hours: 1));

    final id = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 30000,
      dueAt: DateTime(2026, 12, 1),
      reason: '周转',
      accountId: 'acct:零钱',
    );

    final borrow = session.view.borrows.single;
    expect(borrow.id, id);
    expect(borrow.isExternalReceivable, isTrue);
    expect(borrow.isPayable, isFalse);
    expect(borrow.outstandingCents, 30000);
    expect(session.view.receivablesCents, 30000);
    expect(session.view.balancesCents['acct:零钱'], 70000);
    expect(session.view.expenseCents(DateTime(2026, 11)), 0);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);

    clock.value = t0.add(const Duration(hours: 2));
    await advances.settle(borrowId: id, amountCents: 30000);

    expect(session.view.borrows.single.isSettled, isTrue);
    expect(session.view.receivablesCents, 0);
    expect(session.view.balancesCents['acct:零钱'], 100000);
    expect(session.view.expenseCents(DateTime(2026, 11)), 0);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
  });

  test('手动借入：账户余额增加，待还增加，还款后余额恢复且不算支出', () async {
    final (session, clock) = await sessionWithCash();
    final advances = AdvanceUseCase(session: session);
    clock.value = t0.add(const Duration(hours: 1));

    final id = await advances.createPayable(
      externalParty: '小李',
      amountCents: 50000,
      dueAt: DateTime(2026, 12, 5),
      accountId: 'acct:零钱',
    );

    final borrow = session.view.borrows.single;
    expect(borrow.isPayable, isTrue);
    expect(borrow.outstandingCents, 50000);
    expect(session.view.externalPayablesCents, 50000);
    expect(session.view.receivablesCents, 0);
    expect(session.view.balancesCents['acct:零钱'], 150000);
    expect(session.view.expenseCents(DateTime(2026, 11)), 0);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);

    clock.value = t0.add(const Duration(hours: 2));
    await advances.settle(borrowId: id, amountCents: 50000);

    expect(session.view.borrows.single.isSettled, isTrue);
    expect(session.view.externalPayablesCents, 0);
    expect(session.view.balancesCents['acct:零钱'], 100000);
    expect(session.view.expenseCents(DateTime(2026, 11)), 0);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
  });

  test('不指定账户时只记欠条，不动余额也不补流水', () async {
    final (session, _) = await sessionWithCash();
    final advances = AdvanceUseCase(session: session);

    await advances.createReceivable(externalParty: '小王', amountCents: 20000);
    await advances.createPayable(externalParty: '小李', amountCents: 8000);

    expect(session.view.receivablesCents, 20000);
    expect(session.view.externalPayablesCents, 8000);
    expect(session.view.balancesCents['acct:零钱'], 100000);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('手动往来的状态文案区分待收与待还', () async {
    final (session, _) = await sessionWithCash();
    final advances = AdvanceUseCase(session: session);

    await advances.createPayable(externalParty: '小李', amountCents: 8000);
    final borrow = session.view.borrows.single;

    expect(borrow.state, AdvanceState.claimable);
    expect(borrow.advanceKind, AdvanceKind.debt);
    expect(borrow.dueAt, isNull);
  });

  test('收入流水可标记为待还，原始入账不再计收入', () async {
    final (session, clock) = await sessionWithCash();
    await session.run((tx) async {
      tx.append(
        (id, now) => TxnAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountHint: '零钱',
          occurredAt: t0,
          amountCents: 50000,
          direction: Direction.inflow,
          flow: FlowKind.income,
          counterparty: '小李',
          description: '临时周转',
        ),
      );
    });
    final txn = session.view.txnsOf().single;
    clock.value = t0.add(const Duration(minutes: 1));

    final id = await AdvanceUseCase(session: session)
        .markPayable(txnId: txn.id, externalParty: '小李', reason: '临时周转');

    final origin = session.view.txnsOf().single;
    final borrow = session.view.borrows.single;
    expect(borrow.id, id);
    expect(borrow.isPayable, isTrue);
    expect(borrow.toAccountId, 'acct:零钱');
    expect(origin.advanceId, borrow.id);
    expect(origin.advanceRole, AdvanceRole.origin);
    expect(session.view.externalPayablesCents, 50000);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
  });
}
