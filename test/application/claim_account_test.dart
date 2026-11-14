import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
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

Future<LedgerSession> importedSession({List<int>? bytes}) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await ImportBillUseCase(session: session, decode: decodeCsvBytes)(
    bytes: bytes ?? File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
    source: BillSource.wechatCsv,
    rangeStart: DateTime(2026, 10, 1),
    rangeEnd: DateTime(2026, 11, 30),
  );
  return session;
}

void main() {
  test('认领后账户计入资产，期初以认领时刻为准', () async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);

    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:零钱',
    );
    expect(account.claimed, isTrue);
    expect(account.displayName, '微信零钱');
    expect(account.openingBalanceCents, 10000);
    expect(account.openingBalanceAt, t0);
    expect(account.countsAsAsset, isTrue);
    expect(session.view.assetsCents, 10000);
  });

  test('新账户的名字按同一套写法归一成账户 id', () async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);

    await claim(
      name: '工商银行借记卡（5590）',
      type: AccountType.bankCard,
      openingBalanceCents: 30005,
    );

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:工商银行储蓄卡(5590)',
    );
    expect(account.claimed, isTrue);
    expect(account.displayName, '工商银行借记卡（5590）');
    expect(account.openingBalanceCents, 30005);
    expect(session.view.assetsCents, 30005);  });

  test('再次认领同一账户时以最新期初为准', () async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);

    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 20000,
    );

    expect(session.view.assetsCents, 20000);
    expect(session.evidence.decisions.whereType<AccountClaimed>().length, 2);
  });

  test('花呗认领后仍是负债，不计入资产', () async {
    final csv = utf8.encode(
      '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注\n'
      '2026-11-05 12:00:00,商户消费,便利店,水,支出,10.00,花呗,支付成功,42000001,,\n',
    );
    final session = await importedSession(bytes: csv);
    final claim = ClaimAccountUseCase(session: session);

    await claim(
      accountId: 'acct:花呗',
      name: '花呗',
      type: AccountType.huabei,
      openingBalanceCents: -10000,
    );

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:花呗',
    );
    expect(account.isLiability, isTrue);
    expect(account.countsAsAsset, isFalse);
    expect(session.view.assetsCents, 0);
    expect(session.view.balancesCents['acct:花呗'], -10000);
  });

  test('不传 accountId 时按名称生成账户', () async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);

    await claim(
      name: '零钱通',
      type: AccountType.investment,
      openingBalanceCents: 500000,
    );

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:零钱通',
    );
    expect(account.claimed, isTrue);
    expect(account.type, AccountType.investment);
    expect(session.view.balancesCents['acct:零钱通'], 500000);
    expect(session.view.assetsCents, 500000);
  });

  test('账户信息不完整时拒绝写入', () async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);

    await expectLater(
      claim(
        accountId: '',
        name: '微信零钱',
        type: AccountType.wechatWallet,
        openingBalanceCents: 0,
      ),
      throwsArgumentError,
    );
  });
}
