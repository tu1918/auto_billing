import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final t = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({
  String account = '零钱',
  int amount = 1200,
  Direction direction = Direction.outflow,
  FlowHint hint = FlowHint.none,
  String description = '矿泉水',
  DateTime? at,
  int row = 0,
}) =>
    TxnDraft(
      accountHint: account,
      occurredAt: at ?? t,
      amountCents: amount,
      direction: direction,
      counterparty: '便利店',
      description: description,
      externalId: null,
      status: TxnStatus.ok,
      flowHint: hint,
      rowIndex: row,
    );

Evidence evidenceWith(List<TxnDraft> drafts) => fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t,
        rawId: 'r1',
        parserVersion: 1,
        drafts: drafts,
        issues: const [],
      ),
    ]);

void main() {
  test('D-01 一个 Parsed 产出一笔流水与一个待认领账户', () {
    final view = derive(evidenceWith([draft()]));
    expect(view.txns, hasLength(1));
    expect(view.accounts.single.claimed, isFalse);
    expect(view.accounts.single.countsAsAsset, isFalse);
    expect(
      view.pending.where((p) => p.kind == PendingKind.unclaimedAccount),
      hasLength(1),
    );
  });

  test('D-02 收支只统计 income/expense', () {
    final view = derive(evidenceWith([
      draft(amount: 1200, direction: Direction.outflow, row: 0),
      draft(amount: 500, direction: Direction.inflow, row: 1),
      draft(
        amount: 999,
        direction: Direction.outflow,
        hint: FlowHint.transfer,
        row: 2,
      ),
    ]));
    expect(view.expenseCents(DateTime(2026, 11)), 1200);
    expect(view.incomeCents(DateTime(2026, 11)), 500);
  });

  test('D-03 派生与证据顺序无关', () {
    final evidence = evidenceWith([
      draft(amount: 1200, row: 0),
      draft(amount: 500, direction: Direction.inflow, row: 1),
    ]);
    final reversed = evidenceWith([
      draft(amount: 500, direction: Direction.inflow, row: 1),
      draft(amount: 1200, row: 0),
    ]);
    final a = derive(evidence).txns.map((txn) => txn.id).toList();
    final b = derive(reversed).txns.map((txn) => txn.id).toList();
    expect(b, a);
  });

  test('D-04 流水 id 可复现', () {
    final evidence = evidenceWith([draft()]);
    final first = derive(evidence).txns.single.id;
    final second = derive(evidence).txns.single.id;
    expect(first, second);
    expect(first, 'txn:r1:0');
  });
}
