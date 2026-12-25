import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/file_store.dart';
import 'package:flowledger/infra/store/ledger_storage_selector.dart';
import 'package:flowledger/infra/store/sqlite_event_store.dart';
import 'package:flowledger/ports/ledger_store.dart';

final t0 = DateTime.utc(2026, 12, 20, 12);
RawCaptured rawOp(String id) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  source: CaptureKind.bankSms,
  payload: '短信 $id',
  occurredAt: t0,
  meta: const {},
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('flowledger_bootstrap_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('旧 op_log 首次启动迁移到 SQLite，下一启动不再重复导入', () async {
    final legacy = FileStore(directory: dir);
    await legacy.append([rawOp('a'), rawOp('b')], base: 0);

    final first = await selectLedgerStorage(dir);
    expect(first.backend, LedgerStorageBackend.sqlite);
    expect(first.migratedFromJsonl, isTrue);
    expect(identical(first.projectionStore, first.store), isTrue);
    expect(await first.store.version(), 2);
    expect((await first.store.readAll()).map((op) => op.id), ['a', 'b']);
    expect(File('${dir.path}/op_log.jsonl').existsSync(), isFalse);
    expect(File('${dir.path}/op_log.jsonl.migrated').existsSync(), isTrue);
    await (first.store as SqliteEventStore).close();

    final second = await selectLedgerStorage(dir);
    expect(second.backend, LedgerStorageBackend.sqlite);
    expect(second.migratedFromJsonl, isFalse);
    expect(await second.store.version(), 2);
    await (second.store as SqliteEventStore).close();
  });

  test('没有旧账本的全新目录直接选择 SQLite', () async {
    final selected = await selectLedgerStorage(dir);
    expect(selected.backend, LedgerStorageBackend.sqlite);
    expect(await selected.store.version(), 0);
    expect(File('${dir.path}/ledger.sqlite3').existsSync(), isTrue);
    await (selected.store as SqliteEventStore).close();
  });

  test('损坏的 SQLite 文件触发只读回退，不覆盖旧 op_log', () async {
    final legacy = FileStore(directory: dir);
    await legacy.append([rawOp('a')], base: 0);
    await File('${dir.path}/ledger.sqlite3').writeAsString('not-a-database');

    final selected = await selectLedgerStorage(dir);
    expect(selected.backend, LedgerStorageBackend.legacyReadOnly);
    expect(selected.migrationFailure, contains('SQLite'));
    expect((await selected.store.readAll()).map((op) => op.id), ['a']);
    expect(File('${dir.path}/op_log.jsonl').existsSync(), isTrue);
  });

  test('SQLite 不可用时旧 op_log 只读回退，禁止写入且保留源文件', () async {
    final legacy = FileStore(directory: dir);
    await legacy.append([rawOp('a')], base: 0);
    final db = sqlite3.open('${dir.path}/ledger.sqlite3');
    db.execute('''
      CREATE TABLE schema_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    db.execute("INSERT INTO schema_meta VALUES ('schema_version', '999')");
    db.dispose();

    final selected = await selectLedgerStorage(dir);
    expect(selected.backend, LedgerStorageBackend.legacyReadOnly);
    expect(selected.migrationFailure, contains('schema_version'));
    expect(selected.projectionStore, isNull);
    expect((await selected.store.readAll()).map((op) => op.id), ['a']);
    await expectLater(
      selected.store.append([rawOp('b')], base: 1),
      throwsA(isA<StoreFailure>()),
    );
    expect(File('${dir.path}/op_log.jsonl').existsSync(), isTrue);
  });
}
