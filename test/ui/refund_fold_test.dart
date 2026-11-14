import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/widgets/txn_day_section.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

Txn leg({
  required String id,
  required Direction direction,
  required String description,
  TxnStatus status = TxnStatus.refunded,
}) => Txn(
  id: id,
  accountId: 'acct:零钱',
  occurredAt: t0,
  amountCents: 100,
  direction: direction,
  counterparty: '方晶',
  description: description,
  externalId: null,
  status: status,
  flow: FlowKind.expense,
  sources: const {TxnSource.page},
  platforms: const {TxnPlatform.wechat},
  groupId: null,
  rawId: 'raw:init',
  rowIndex: 0,
);

void main() {
  test('U-04 退款对折叠成一行，展开两条', () {
    final original = leg(
      id: 'txn:wechat:raw:init:out',
      direction: Direction.outflow,
      description: '微信转账',
    );
    final refund = leg(
      id: 'txn:wechat:raw:init:refund',
      direction: Direction.inflow,
      description: '微信转账退还',
    );
    final entries = displayTxnEntries(
      [original, refund],
      const {},
      refundPairs: {
        original.id: [original.id, refund.id],
      },
    );
    expect(entries.single, isA<TxnRefundEntry>());
    final entry = entries.single as TxnRefundEntry;
    expect(entry.original.id, original.id);
    expect(entry.refund.id, refund.id);
  });

  test('U-04b 只显示一条腿时不折叠', () {
    final original = leg(
      id: 'txn:wechat:raw:init:out',
      direction: Direction.outflow,
      description: '微信转账',
    );
    final entries = displayTxnEntries(
      [original],
      const {},
      refundPairs: {
        original.id: [original.id, 'txn:wechat:raw:init:refund'],
      },
    );
    expect(entries.single, isA<TxnSingleEntry>());
  });
}
