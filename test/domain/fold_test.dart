import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/op.dart';

final t = DateTime(2026, 11, 5, 12, 0);

Parsed parsed(String id, {required String rawId, required int version, required int amount}) =>
    Parsed(
      id: id,
      deviceId: 'dev',
      recordedAt: t,
      rawId: rawId,
      parserVersion: version,
      drafts: [
        TxnDraft(
          accountHint: '零钱',
          occurredAt: t,
          amountCents: amount,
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

List<Op> generateOps({required int seed, required int count}) {
  final random = Random(seed);
  final ops = <Op>[];
  for (var i = 0; i < count; i++) {
    final id = 'op-$i';
    final rawId = 'raw-${random.nextInt(40)}';
    final kind = random.nextInt(10);
    final at = t.add(Duration(minutes: random.nextInt(4000)));
    ops.add(switch (kind) {
      0 || 1 || 2 => RawCaptured(
          id: id,
          deviceId: 'dev',
          recordedAt: at,
          source: CaptureKind.values[random.nextInt(CaptureKind.values.length)],
          payload: 'raw $i',
          occurredAt: at,
          meta: const {},
        ),
      3 || 4 || 5 => Parsed(
          id: id,
          deviceId: 'dev',
          recordedAt: at,
          rawId: rawId,
          parserVersion: random.nextInt(3),
          drafts: [
            TxnDraft(
              accountHint: '零钱',
              occurredAt: at,
              amountCents: random.nextInt(5000),
              direction: Direction.values[random.nextInt(2)],
              counterparty: 'x',
              description: 'y',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: i,
            ),
          ],
          issues: const [],
        ),
      6 => FieldLocked(
          id: id,
          deviceId: 'dev',
          recordedAt: at,
          txnId: 'txn-$i',
          field: 'counterparty',
          value: 'z',
        ),
      7 => TransferConfirmed(
          id: id,
          deviceId: 'dev',
          recordedAt: at,
          txnIds: ['txn-$i', 'txn-${i + 1}'],
        ),
      8 => TxnDeleted(id: id, deviceId: 'dev', recordedAt: at, txnId: 'txn-$i'),
      _ => ImportBatchRecorded(
          id: id,
          deviceId: 'dev',
          recordedAt: at,
          batchId: 'batch-$i',
          source: CaptureKind.csvWechat,
          rangeStart: at,
          rangeEnd: at,
          rows: 1,
          newTxns: 1,
          merged: 0,
          issues: 0,
          rejectedReason: null,
        ),
    });
  }
  return ops;
}

void main() {
  test('F-01 同一 raw 的 Parsed 取最高版本', () {
    final evidence = fold([
      parsed('b', rawId: 'a', version: 1, amount: 100),
      parsed('c', rawId: 'a', version: 2, amount: 200),
    ]);
    expect(evidence.parsedByRaw['a']!.drafts.single.amountCents, 200);
  });

  test('F-02 重复投递同一个 op 不产生副作用', () {
    final op = parsed('b', rawId: 'a', version: 1, amount: 100);
    final evidence = fold([op, op]);
    expect(evidence.parsedByRaw['a']!.drafts.single.amountCents, 100);
    expect(evidence.decisions, isEmpty);
  });

  test('F-03 fold 等价于逐个 apply', () {
    final ops = generateOps(seed: 7, count: 200);
    final oneShot = fold(ops);
    final incremental = ops.fold(Evidence.empty(), (e, op) => e.apply(op));
    expect(incremental.toJson(), oneShot.toJson());
    expect(oneShot.decisions, isNotEmpty);
  });

  test('F-04 用户决定保持到达顺序', () {
    final ops = generateOps(seed: 11, count: 200)
        .where((op) => op is FieldLocked || op is TxnDeleted)
        .toList();
    final evidence = fold(ops);
    expect(
      evidence.decisions.map((op) => op.id).toList(),
      ops.map((op) => op.id).toList(),
    );
  });
}
