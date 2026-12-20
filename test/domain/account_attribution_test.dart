import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/account_attribution.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/op.dart';

final _t0 = DateTime(2026, 12, 13, 10);

Evidence _evidence(String accountHint) => fold([
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: _t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: accountHint,
        occurredAt: _t0,
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '便利店',
        description: '午饭',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
  ),
]);

void main() {
  test('账户开启时从账户提示派生候选归因', () {
    final view = derive(_evidence('零钱'));

    expect(view.accountAttributions, hasLength(1));
    final attribution = view.accountAttributions.single;
    expect(attribution.txnId, 'txn:r1:0');
    expect(attribution.accountId, 'acct:零钱');
    expect(attribution.role, AccountAttributionRole.funding);
    expect(attribution.status, AccountAttributionStatus.candidate);
    expect(view.attributionOf(attribution.txnId), same(attribution));
  });

  test('账户关闭时不产生归因', () {
    final view = derive(
      _evidence('零钱'),
      const DerivationConfig(accountTrackingEnabled: false),
    );

    expect(view.accountAttributions, isEmpty);
    expect(view.attributionOf('txn:r1:0'), isNull);
  });

  test('用户明确修改账户时归因标记为确认', () {
    final view = derive(
      _evidence('零钱').apply(
        FieldLocked(
          id: 'lock-account',
          deviceId: 'dev',
          recordedAt: _t0,
          txnId: 'txn:r1:0',
          field: 'accountId',
          value: 'acct:招商银行储蓄卡(5590)',
        ),
      ),
    );

    expect(view.txnsOf().single.accountId, 'acct:招商银行储蓄卡(5590)');
    final attribution = view.attributionOf('txn:r1:0')!;
    expect(attribution.accountId, 'acct:招商银行储蓄卡(5590)');
    expect(attribution.status, AccountAttributionStatus.confirmed);
    expect(attribution.origin, 'manual');
  });
}
