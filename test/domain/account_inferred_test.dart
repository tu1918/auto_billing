import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/op.dart';

final t = DateTime(2026, 11, 5, 12);

TxnDraft draft({
  required bool inferred,
  String account = '微信零钱',
}) => TxnDraft(
  accountHint: account,
  occurredAt: t,
  amountCents: 1200,
  direction: Direction.outflow,
  counterparty: '便利店',
  description: '微信支付通知',
  externalId: null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: 0,
  accountInferred: inferred,
  channel: 'wechat',
);

Evidence evidenceWith({required bool inferred, List<Op> extra = const []}) =>
    fold([
      RawCaptured(
        id: 'r1',
        deviceId: 'dev',
        recordedAt: t,
        source: CaptureKind.wechatNotify,
        payload: '',
        occurredAt: t,
        meta: const {},
      ),
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t,
        rawId: 'r1',
        parserVersion: 1,
        drafts: [draft(inferred: inferred)],
        issues: const [],
      ),
      ...extra,
    ]);

const config = DerivationConfig(
  appDefaultAccounts: {'wechat': 'acct:招商银行'},
);

void main() {
  test('未识别账户先按应用默认账户显示，但未读且不计入余额', () {
    final view = derive(evidenceWith(inferred: true), config);

    expect(view.txnsOf().single.accountId, 'acct:招商银行');
    expect(view.txnsOf().single.isAccountUnread, isTrue);
    expect(view.balancesCents['acct:招商银行'], 0);
    // 统计口径仍按这笔钱已经发生来算。
    expect(view.expenseCents(DateTime(2026, 11)), 1200);
  });

  test('已读落账户锁后才计入余额', () {
    final view = derive(
      evidenceWith(
        inferred: true,
        extra: [
          FieldLocked(
            id: 'l1',
            deviceId: 'dev',
            recordedAt: t,
            txnId: 'txn:r1:0',
            field: 'accountId',
            value: 'acct:招商银行',
          ),
        ],
      ),
      config,
    );

    expect(view.txnsOf().single.isAccountUnread, isFalse);
    expect(view.balancesCents['acct:招商银行'], -1200);
  });

  test('原文识别到账户时不被应用默认账户覆盖', () {
    final view = derive(evidenceWith(inferred: false), config);

    expect(view.txnsOf().single.accountId, 'acct:零钱');
    expect(view.txnsOf().single.isAccountUnread, isFalse);
  });

  test('没有配置应用默认账户时仍用解析器兜底，并保持未读', () {
    final view = derive(
      evidenceWith(inferred: true),
      const DerivationConfig(),
    );

    expect(view.txnsOf().single.accountId, 'acct:零钱');
    expect(view.txnsOf().single.isAccountUnread, isTrue);
  });
}
