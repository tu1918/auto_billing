import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/dedupe.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

Txn txn({
  required String id,
  String account = '零钱',
  required int amount,
  Direction direction = Direction.outflow,
  DateTime? at,
  required TxnSource source,
  String? externalId,
  String counterparty = '',
  String description = '',
}) =>
    Txn(
      id: id,
      accountId: 'acct:$account',
      occurredAt: at ?? t0,
      amountCents: amount,
      direction: direction,
      counterparty: counterparty,
      description: description,
      externalId: externalId,
      status: TxnStatus.ok,
      flow: FlowKind.expense,
      sources: {source},
      groupId: null,
      rawId: 'r',
      rowIndex: 0,
    );

void main() {
  test('U-01 通知与账单同笔合并，账单为准', () {
    final merged = mergeTxns([
      txn(id: 'n1', amount: 1200, at: t0, source: TxnSource.notify),
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 3)),
        source: TxnSource.csv,
        externalId: '4200001234567890',
        counterparty: '便利店',
      ),
    ]);
    expect(merged.txns, hasLength(1));
    expect(merged.txns.single.id, 'c1');
    expect(merged.txns.single.externalId, '4200001234567890');
    expect(merged.txns.single.sources, {TxnSource.csv, TxnSource.notify});
  });

  test('U-02 金额不同不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', amount: 1200, source: TxnSource.notify),
      txn(id: 'c1', amount: 1201, source: TxnSource.csv),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-03 超出时间窗口不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', amount: 1200, at: t0, source: TxnSource.notify),
      txn(
        id: 'c1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 11)),
        source: TxnSource.csv,
      ),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-04 不同账户不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', account: '零钱', amount: 1200, source: TxnSource.notify),
      txn(
        id: 'c1',
        account: '招商银行储蓄卡(1234)',
        amount: 1200,
        source: TxnSource.csv,
      ),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-05 方向相反不合并', () {
    final merged = mergeTxns([
      txn(id: 'n1', amount: 1200, direction: Direction.outflow, source: TxnSource.notify),
      txn(id: 'c1', amount: 1200, direction: Direction.inflow, source: TxnSource.csv),
    ]);
    expect(merged.txns, hasLength(2));
  });

  test('U-06 平台订单明细并入支付渠道账单', () {
    final merged = mergeTxns([
      txn(id: 'jd1', amount: 1200, at: t0, source: TxnSource.marketplace),
      txn(
        id: 'wx1',
        amount: 1200,
        at: t0.add(const Duration(minutes: 1)),
        source: TxnSource.csv,
      ),
    ]);

    expect(merged.txns, hasLength(1));
    expect(merged.txns.single.id, 'wx1');
    expect(merged.txns.single.sources, {TxnSource.csv, TxnSource.marketplace});
  });
}
