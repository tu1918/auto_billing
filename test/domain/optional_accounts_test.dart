import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final _t0 = DateTime(2026, 12, 13, 12);

final class _Clock implements Clock {
  @override
  DateTime now() => _t0;
}

final class _Ids implements IdGen {
  var _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

void main() {
  test('账户关闭时普通流水没有账户但仍计入报表', () {
    final view = derive(
      fold([
        TxnAdded(
          id: 'm1',
          deviceId: 'dev',
          recordedAt: _t0,
          accountHint: null,
          occurredAt: _t0,
          amountCents: 1250,
          direction: Direction.outflow,
          flow: FlowKind.expense,
          counterparty: '便利店',
          description: '午饭',
        ),
      ]),
      const DerivationConfig(accountTrackingEnabled: false),
    );

    final txn = view.txnsOf().single;
    expect(txn.accountId, isNull);
    expect(txn.effects.accountDeltaCents, 0);
    expect(txn.effects.economicExpenseCents, 1250);
    expect(view.expenseCents(_t0), 1250);
    expect(view.accounts, isEmpty);
    expect(view.balancesCents, isEmpty);
  });

  test('手工记一笔在账户关闭时可以不传账户', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    await session.load();

    final txnId = await AddTxnUseCase(session: session)(
      accountHint: null,
      amountCents: 1250,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _t0,
      description: '午饭',
    );

    expect(txnId, isNotNull);
    expect(session.view.txnsOf().single.accountId, isNull);
    expect(session.view.expenseCents(_t0), 1250);
  });

  test('账户关闭时即使旧账本有账户证据也不暴露账户列表', () {
    final view = derive(
      fold([
        AccountClaimed(
          id: 'a1',
          deviceId: 'dev',
          recordedAt: _t0,
          accountId: 'acct:微信零钱',
          name: '微信零钱',
          type: AccountType.wechatWallet,
          openingBalanceCents: 10000,
        ),
      ]),
      const DerivationConfig(accountTrackingEnabled: false),
    );

    expect(view.accounts, isEmpty);
    expect(view.balancesCents, isEmpty);
    expect(view.netInvestedCents, isEmpty);
  });
}
