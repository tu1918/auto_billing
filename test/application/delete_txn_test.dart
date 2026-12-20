import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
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

List<Op> singleOutflowOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 10),
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '便利店',
        description: '午饭',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
    ],
    issues: const [],
  ),
];

/// 支付宝账单只记外层账户一侧，小荷包对侧由派生层补出来。
List<Op> pouchTransferOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '账户余额',
        occurredAt: DateTime(2026, 10, 29, 12, 13, 32),
        amountCents: 10000,
        direction: Direction.inflow,
        counterparty: '支付宝小荷包(恋爱基金)',
        description: '支付宝小荷包-转出到余额',
        externalId: 'e1',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
    ],
    issues: const [],
  ),
];

void main() {
  test('D-01 删除账单流水写一条删除证据并从视图消失', () async {
    final session = await sessionWith(singleOutflowOps());
    final txn = session.view.txnsOf().single;

    await DeleteTxnUseCase(session: session)(txn.id);

    expect(session.evidence.decisions.whereType<TxnDeleted>(), hasLength(1));
    expect(session.view.txnsOf(), isEmpty);
    expect(session.view.balancesCents[txn.accountId], 0);
  });

  test('D-02 手动记账的流水也能删除', () async {
    final session = await sessionWith(const []);
    await AddTxnUseCase(session: session)(
      accountHint: '现金',
      amountCents: 2550,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 9, 18),
      description: '晚饭',
    );
    final txn = session.view.txnsOf().single;

    await DeleteTxnUseCase(session: session)(txn.id);

    expect(session.view.txnsOf(), isEmpty);
  });

  test('D-03 派生补出的小荷包对侧也能删除', () async {
    final session = await sessionWith(pouchTransferOps());
    final pouch = session.view.txnsOf().singleWhere(
      (txn) => txn.id.startsWith('pouch:'),
    );

    await DeleteTxnUseCase(session: session)(pouch.id);

    expect(session.view.txnsOf().map((txn) => txn.id), isNot(contains(pouch.id)));
    expect(
      session.view.txnsOf().where((txn) => txn.id.startsWith('txn:')),
      hasLength(1),
    );
  });

  test('D-04 缺少流水 id 时拒绝删除', () async {
    final session = await sessionWith(const []);
    await expectLater(
      DeleteTxnUseCase(session: session)('  '),
      throwsArgumentError,
    );
  });
}
