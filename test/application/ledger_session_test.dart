import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/ledger_store.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

RawCaptured rawOp(String id, DateTime now, String payload) => RawCaptured(
      id: id,
      deviceId: 'dev',
      recordedAt: now,
      source: CaptureKind.bankSms,
      payload: payload,
      occurredAt: now,
      meta: const {},
    );

Parsed parsedOp(String id, DateTime now) => Parsed(
      id: id,
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'raw-$id',
      parserVersion: 1,
      drafts: [
        TxnDraft(
          accountHint: '零钱',
          occurredAt: now,
          amountCents: 1200,
          direction: Direction.outflow,
          counterparty: '便利店',
          description: '矿泉水',
          externalId: null,
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: 0,
        ),
      ],
      issues: const [],
    );

LedgerSession session({LedgerStore? store}) => LedgerSession(
      store: store ?? MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );

void main() {
  test('L-01 并发写入串行化，不丢更新', () async {
    final store = MemoryStore();
    final subject = session(store: store);
    await Future.wait([
      subject.run((tx) async {
        tx.append((id, now) => rawOp(id, now, 'A'));
      }),
      subject.run((tx) async {
        tx.append((id, now) => rawOp(id, now, 'B'));
      }),
    ]);
    expect(await store.readAll(), hasLength(2));
  });

  test('L-02 版本过期返回拒绝', () async {
    final store = MemoryStore();
    await store.append([rawOp('a', t0, 'A')], base: 0);
    final result = await store.append([rawOp('b', t0, 'B')], base: 0);
    expect(result, isA<AppendRejected>());
  });

  test('L-03 提交失败时整批不写入', () async {
    final store = MemoryStore(failOn: (ops) => ops.length > 1);
    await expectLater(
      session(store: store).run((tx) async {
        tx.append((id, now) => rawOp(id, now, 'A'));
        tx.append((id, now) => rawOp(id, now, 'B'));
      }),
      throwsA(isA<StoreFailure>()),
    );
    expect(await store.readAll(), isEmpty);
  });

  test('L-04 成功后视图已重算', () async {
    final subject = session();
    await subject.run((tx) async {
      tx.append((id, now) => parsedOp(id, now));
    });
    expect(subject.view.txnsOf(), hasLength(1));
  });

  test('L-05 用例抛异常时不写入也不改视图', () async {
    final store = MemoryStore();
    final subject = session(store: store);
    await expectLater(
      subject.run((tx) async {
        tx.append((id, now) => rawOp(id, now, 'A'));
        throw StateError('boom');
      }),
      throwsA(isA<StateError>()),
    );
    expect(await store.readAll(), isEmpty);
    expect(subject.view.txnsOf(), isEmpty);
  });
}
