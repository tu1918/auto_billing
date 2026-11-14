import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/dedupe.dart';

final t0 = DateTime(2026, 11, 14, 10);

TxnDraft pendingDraft({TxnStatus status = TxnStatus.pending}) => TxnDraft(
  accountHint: '零钱',
  occurredAt: t0,
  amountCents: 100,
  direction: Direction.outflow,
  counterparty: '方晶',
  description: '微信转账',
  externalId: null,
  status: status,
  flowHint: FlowHint.none,
  rowIndex: 0,
);

LedgerView viewOf(List<TxnDraft> drafts, [List<Op> extra = const []]) =>
    derive(
      fold([
        AccountClaimed(
          id: 'c',
          deviceId: 'dev',
          recordedAt: t0.subtract(const Duration(minutes: 1)),
          accountId: 'acct:零钱',
          name: '零钱',
          type: AccountType.wechatWallet,
          openingBalanceCents: 1000,
        ),
        Parsed(
          id: 'p',
          deviceId: 'dev',
          recordedAt: t0,
          rawId: 'raw:a',
          parserVersion: 1,
          drafts: drafts,
          issues: const [],
        ),
        ...extra,
      ]),
    );

void main() {
  test('T-01 待确认转账计入支出与余额', () {
    final view = viewOf([pendingDraft()]);
    expect(view.expenseCents(DateTime(2026, 11)), 100);
    expect(view.balancesCents['acct:零钱'], 900);
  });

  test('T-02 合并时待确认状态优先于正常，退款仍最优先', () {
    expect(
      mergeStatusOf([TxnStatus.ok, TxnStatus.pending]),
      TxnStatus.pending,
    );
    expect(
      mergeStatusOf([TxnStatus.pending, TxnStatus.refunded]),
      TxnStatus.refunded,
    );
  });
}
