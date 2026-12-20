import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_account.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 18, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> emptySession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  test('删除账户只隐藏账户，不动流水，同名账户之后还能重新添加', () async {
    final session = await emptySession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );

    expect(
      session.view.accounts.where((account) => account.id == 'acct:零钱'),
      isNotEmpty,
    );

    await DeleteAccountUseCase(session: session)('acct:零钱');

    final account = session.view.accounts
        .where((item) => item.id == 'acct:零钱')
        .single;
    expect(account.deleted, isTrue);
    expect(account.countsAsAsset, isFalse);
    expect(session.view.assetsCents, 0);

    await claim(
      accountId: 'acct:零钱',
      name: '零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 20000,
    );
    final revived = session.view.accounts
        .where((item) => item.id == 'acct:零钱')
        .single;
    expect(revived.deleted, isFalse);
    expect(session.view.assetsCents, 20000);
  });

  test('有流水的账户也能删，流水保留并继续计入收支', () async {
    final session = await emptySession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 500,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: t0.add(const Duration(hours: 1)),
      description: '午饭',
    );

    await DeleteAccountUseCase(session: session)('acct:零钱');

    expect(session.view.txnsOf(), hasLength(1));
    expect(session.view.txnsOf().single.accountId, 'acct:零钱');
    expect(session.view.expenseCents(DateTime(2026, 11)), 500);
    expect(
      session.view.accounts.where((account) => account.id == 'acct:零钱').single.deleted,
      isTrue,
    );
  });

  test('AccountDeleted 能 JSON 往返', () {
    final op = AccountDeleted(
      id: 'op-1',
      deviceId: 'dev',
      recordedAt: t0,
      accountId: 'acct:零钱',
    );
    expect(Op.fromJson(op.toJson()).toJson(), op.toJson());
  });
}
