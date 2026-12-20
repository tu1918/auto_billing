import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/op_log_importer.dart';
import 'package:flowledger/ports/ledger_store.dart';

final t0 = DateTime.utc(2026, 12, 20, 11);

RawCaptured rawOp(String id) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  source: CaptureKind.bankSms,
  payload: '短信 $id',
  occurredAt: t0,
  meta: const {},
);

String jsonLine(int base, List<Op> ops, {int format = 1}) {
  return '${jsonEncode({
    'format': format,
    'base': base,
    'ops': [for (final op in ops) op.toJson()],
  })}\n';
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('flowledger_importer_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('保留原批次边界并分配连续 seq 的前置数据', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString(
      '${jsonLine(0, [rawOp('a'), rawOp('b')])}${jsonLine(2, [rawOp('c')])}',
    );

    final imported = await OpLogImporter().read(file);
    expect(imported.batches, hasLength(2));
    expect(imported.batches.first.base, 0);
    expect(imported.batches.first.ops.map((op) => op.id), ['a', 'b']);
    expect(imported.batches.last.base, 2);
    expect(imported.opCount, 3);
  });

  test('空文件成功导入为空', () async {
    final file = File('${dir.path}/op_log.jsonl')..writeAsStringSync('');
    final imported = await OpLogImporter().read(file);
    expect(imported.batches, isEmpty);
    expect(imported.opCount, 0);
  });

  test('忽略末尾未换行的半行，完整前缀仍可导入', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString('${jsonLine(0, [rawOp('a')])}{"format":1');
    final imported = await OpLogImporter().read(file);
    expect(imported.opCount, 1);
  });

  test('中间坏 JSON 行明确失败', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString('{oops\n${jsonLine(0, [rawOp('a')])}');
    await expectLater(OpLogImporter().read(file), throwsA(isA<StoreFailure>()));
  });

  test('base 不连续明确失败', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString(
      '${jsonLine(0, [rawOp('a')])}${jsonLine(2, [rawOp('b')])}',
    );
    await expectLater(OpLogImporter().read(file), throwsA(isA<StoreFailure>()));
  });

  test('跨批次重复 event id 明确失败', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString(
      '${jsonLine(0, [rawOp('same')])}${jsonLine(1, [rawOp('same')])}',
    );
    await expectLater(OpLogImporter().read(file), throwsA(isA<StoreFailure>()));
  });

  test('未知 op kind 明确失败，不静默跳过', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString(
      '${jsonEncode({
        'format': 1,
        'base': 0,
        'ops': [
          {'format': 1, 'kind': 'futureOp', 'id': 'a', 'deviceId': 'dev', 'recordedAt': t0.toIso8601String()},
        ],
      })}\n',
    );
    await expectLater(OpLogImporter().read(file), throwsA(isA<StoreFailure>()));
  });

  test('不支持的格式版本明确失败', () async {
    final file = File('${dir.path}/op_log.jsonl');
    await file.writeAsString(jsonLine(0, [rawOp('a')], format: 2));
    await expectLater(OpLogImporter().read(file), throwsA(isA<StoreFailure>()));
  });
}
