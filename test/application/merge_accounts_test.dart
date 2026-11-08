import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

final t0 = DateTime(2026, 12, 1, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> importedSession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await ImportBillUseCase(session: session, decode: decodeCsvBytes)(
    bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
    source: BillSource.wechatCsv,
    rangeStart: DateTime(2026, 10, 1),
    rangeEnd: DateTime(2026, 11, 30),
  );
  return session;
}

void main() {
  test('合并后流水归到目标账户，只留下一个逻辑账户', () async {
    final session = await importedSession();
    final merge = MergeAccountsUseCase(session: session);

    await merge(fromAccountId: 'acct:招商银行储蓄卡(1234)', intoAccountId: 'acct:零钱');

    final view = session.view;
    expect(view.accounts, hasLength(1));
    expect(view.accounts.single.id, 'acct:零钱');
    expect(view.txns.every((txn) => txn.accountId == 'acct:零钱'), isTrue);
    expect(session.evidence.decisions.whereType<AccountMerged>(), hasLength(1));
  });

  test('两个账户都有认领时，目标账户的名称与余额优先', () async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:招商银行储蓄卡(1234)',
      name: '旧小荷包',
      type: AccountType.savingsPouch,
      openingBalanceCents: 10000,
    );
    await claim(
      accountId: 'acct:零钱',
      name: '新小荷包',
      type: AccountType.savingsPouch,
      openingBalanceCents: 20000,
    );

    await MergeAccountsUseCase(session: session)(
      fromAccountId: 'acct:招商银行储蓄卡(1234)',
      intoAccountId: 'acct:零钱',
    );

    final account = session.view.accounts.single;
    expect(account.id, 'acct:零钱');
    expect(account.displayName, '新小荷包');
    expect(account.openingBalanceCents, 20000);
    expect(session.view.assetsCents, 20000);
  });

  test('不能把账户合并到它自己', () async {
    final session = await importedSession();
    final merge = MergeAccountsUseCase(session: session);

    await expectLater(
      merge(fromAccountId: 'acct:零钱', intoAccountId: 'acct:零钱'),
      throwsArgumentError,
    );
  });
}
