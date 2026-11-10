import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/payment_path.dart';
import 'package:flowledger/domain/rules/path_matching.dart';

final t0 = DateTime(2026, 11, 7, 12, 0);

Txn txn({
  required String id,
  required PaymentLayer layer,
  int amount = 1000,
  DateTime? at,
  Direction direction = Direction.outflow,
  String? externalId,
  String? parentExternalId,
  String? channel,
}) => Txn(
  id: id,
  accountId: 'acct:零钱',
  occurredAt: at ?? t0,
  amountCents: amount,
  direction: direction,
  counterparty: '',
  description: '',
  externalId: externalId,
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'raw',
  rowIndex: 0,
  layer: layer,
  parentExternalId: parentExternalId,
  channel: channel,
);

const config = DerivationConfig();

void main() {
  test('PM-01 订单、支付、资金腿凑成完整路径', () {
    final result = matchPaths([
      txn(id: 'o1', layer: PaymentLayer.order, at: t0),
      txn(
        id: 'p1',
        layer: PaymentLayer.payment,
        at: t0.add(const Duration(minutes: 1)),
      ),
      txn(
        id: 'l1',
        layer: PaymentLayer.leg,
        at: t0.add(const Duration(minutes: 2)),
      ),
    ], config);

    expect(result.pending, isEmpty);
    expect(result.paths, hasLength(1));
    final path = result.paths.single;
    expect(path.orderTxnId, 'o1');
    expect(path.paymentTxnId, 'p1');
    expect(path.legTxnId, 'l1');
    expect(path.state, PathState.complete);
    expect(path.confidence, 1.0);
  });

  test('PM-02 只有订单与支付时标记缺资金腿', () {
    final result = matchPaths([
      txn(id: 'o1', layer: PaymentLayer.order, at: t0),
      txn(
        id: 'p1',
        layer: PaymentLayer.payment,
        at: t0.add(const Duration(minutes: 1)),
      ),
    ], config);

    expect(result.paths.single.state, PathState.missingLeg);
    expect(result.paths.single.legTxnId, isNull);
  });

  test('PM-03 两笔等额订单与一条支付不自动选', () {
    final result = matchPaths([
      txn(id: 'o1', layer: PaymentLayer.order, at: t0),
      txn(
        id: 'o2',
        layer: PaymentLayer.order,
        at: t0.add(const Duration(minutes: 1)),
      ),
      txn(
        id: 'p1',
        layer: PaymentLayer.payment,
        at: t0.add(const Duration(minutes: 2)),
      ),
    ], config);

    expect(
      result.paths.where((path) => path.state == PathState.complete),
      isEmpty,
    );
    final pending = result.pending.singleWhere(
      (item) => item.kind == PendingKind.pathCandidate,
    );
    expect(pending.candidatePaths, hasLength(2));
    expect(pending.candidatePaths.map((path) => path.first).toSet(), {
      'o1',
      'o2',
    });
  });

  test('PM-04 商家单号强键不受时间窗限制', () {
    final result = matchPaths([
      txn(id: 'o1', layer: PaymentLayer.order, at: t0, externalId: 'ORDER-1'),
      txn(
        id: 'p1',
        layer: PaymentLayer.payment,
        at: t0.add(const Duration(hours: 3)),
        parentExternalId: 'ORDER-1',
      ),
      txn(
        id: 'l1',
        layer: PaymentLayer.leg,
        at: t0.add(const Duration(hours: 3, minutes: 1)),
      ),
    ], config);

    expect(result.paths.single.state, PathState.complete);
    expect(result.paths.single.orderTxnId, 'o1');
    expect(result.paths.single.paymentTxnId, 'p1');
  });

  test('PM-05 一条支付只配一条资金腿，另一条单独成路径', () {
    final result = matchPaths([
      txn(
        id: 'p1',
        layer: PaymentLayer.payment,
        at: t0.add(const Duration(minutes: 1)),
      ),
      txn(id: 'l1', layer: PaymentLayer.leg, at: t0),
      txn(
        id: 'l2',
        layer: PaymentLayer.leg,
        at: t0.add(const Duration(minutes: 5)),
      ),
    ], config);

    final attached = result.paths
        .where((path) => path.paymentTxnId == 'p1')
        .toList();
    expect(attached, hasLength(1));
    expect(attached.single.legTxnId, 'l1');
    final orphan = result.paths.singleWhere((path) => path.legTxnId == 'l2');
    expect(orphan.paymentTxnId, isNull);
    expect(orphan.state, PathState.missingPayment);
  });
}
