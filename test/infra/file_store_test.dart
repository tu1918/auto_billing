import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/file_store.dart';
import 'package:flowledger/ports/ledger_store.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

RawCaptured rawOp(String id, {String payload = '消费 12.00 元'}) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  source: CaptureKind.bankSms,
  payload: payload,
  occurredAt: t0,
  meta: const {},
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('flowledger_store_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('F-01 重启后能读回已提交的 op 与版本', () async {
    final store = FileStore(directory: dir);
    await store.append([rawOp('a'), rawOp('b')], base: 0);

    final reopened = FileStore(directory: dir);
    expect(await reopened.version(), 2);
    final ops = await reopened.readAll();
    expect(ops.map((op) => op.id), ['a', 'b']);
    expect((ops.first as RawCaptured).payload, '消费 12.00 元');
  });

  test('F-02 崩溃留下的半行被丢弃，之后的写入仍可用', () async {
    final store = FileStore(directory: dir);
    await store.append([rawOp('a')], base: 0);
    await File('${dir.path}/op_log.jsonl')
        .writeAsString('{"format":1,"base":1,"ops":[', mode: FileMode.append);

    final reopened = FileStore(directory: dir);
    expect(await reopened.version(), 1);

    await reopened.append([rawOp('b')], base: 1);
    final third = FileStore(directory: dir);
    expect(await third.version(), 2);
    expect((await third.readAll()).map((op) => op.id), ['a', 'b']);
  });

  test('F-03 中间行损坏时拒绝服务，不静默丢数据', () async {
    final store = FileStore(directory: dir);
    await store.append([rawOp('a')], base: 0);
    await store.append([rawOp('b')], base: 1);

    final file = File('${dir.path}/op_log.jsonl');
    final lines = (await file.readAsString()).split('\n');
    lines[0] = '{oops';
    await file.writeAsString(lines.join('\n'));

    final reopened = FileStore(directory: dir);
    await expectLater(reopened.readAll(), throwsA(isA<StoreFailure>()));
  });
}
