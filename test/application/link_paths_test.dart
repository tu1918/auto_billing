import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/payment_path.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

TxnDraft layerDraft({
  required PaymentLayer layer,
  required int rowIndex,
  required DateTime at,
}) => TxnDraft(
  accountHint: switch (layer) {
    PaymentLayer.order => '美团',
    PaymentLayer.payment => '支付宝余额',
    PaymentLayer.leg => '工商银行借记卡(1234)',
  },
  occurredAt: at,
  amountCents: 3000,
  direction: Direction.outflow,
  counterparty: '美团',
  description: '外卖',
  externalId: layer == PaymentLayer.order ? 'ORDER-1' : null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: rowIndex,
  layer: layer,
);

List<Op> pathOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      layerDraft(
        layer: PaymentLayer.order,
        rowIndex: 1,
        at: DateTime(2026, 11, 9, 12),
      ),
      layerDraft(
        layer: PaymentLayer.payment,
        rowIndex: 2,
        at: DateTime(2026, 11, 9, 12, 1),
      ),
      layerDraft(
        layer: PaymentLayer.leg,
        rowIndex: 3,
        at: DateTime(2026, 11, 9, 12, 2),
      ),
    ],
    issues: const [],
  ),
];

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

const orderId = 'txn:r1:1';
const paymentId = 'txn:r1:2';
const legId = 'txn:r1:3';

void main() {
  test('LP-01 确认路径写入分层 op 并立即生效', () async {
    final session = await sessionWith(pathOps());

    await LinkPathsUseCase(session: session)
        .confirm(txnIds: const [orderId, paymentId, legId]);

    final linked = session.evidence.decisions.whereType<PathLinked>().single;
    expect(linked.orderTxnId, orderId);
    expect(linked.paymentTxnId, paymentId);
    expect(linked.legTxnId, legId);

    final path = session.view.paths.single;
    expect(path.state, PathState.complete);
    expect(path.orderTxnId, orderId);
    expect(path.paymentTxnId, paymentId);
    expect(path.legTxnId, legId);
  });

  test('LP-02 空列表与不存在的流水都拒绝', () async {
    final session = await sessionWith(pathOps());
    final useCase = LinkPathsUseCase(session: session);

    await expectLater(useCase.confirm(txnIds: const []), throwsArgumentError);
    await expectLater(
      useCase.confirm(txnIds: const [orderId, 'txn:nope:1']),
      throwsArgumentError,
    );
    await expectLater(useCase.reject(txnIds: const []), throwsArgumentError);
  });

  test('LP-03 拒绝组合后不再自动配对', () async {
    final session = await sessionWith(pathOps());

    await LinkPathsUseCase(session: session)
        .reject(txnIds: const [orderId, paymentId]);

    expect(session.evidence.decisions.whereType<PathRejected>().single.txnIds, [
      orderId,
      paymentId,
    ]);
    final combined = session.view.paths.where(
      (path) => path.orderTxnId == orderId && path.paymentTxnId == paymentId,
    );
    expect(combined, isEmpty);
  });
}
