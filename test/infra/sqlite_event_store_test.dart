import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/file_store.dart';
import 'package:flowledger/infra/store/sqlite_event_store.dart';
import 'package:flowledger/infra/store/sqlite_schema.dart';
import 'package:flowledger/ports/ledger_store.dart';

final t0 = DateTime.utc(2026, 12, 20, 10, 30);

RawCaptured rawOp(String id, {String payload = '消费 12.00 元', DateTime? at}) =>
    RawCaptured(
      id: id,
      deviceId: 'dev',
      recordedAt: at ?? t0,
      source: CaptureKind.bankSms,
      payload: payload,
      occurredAt: at ?? t0,
      meta: const {'sender': '95588'},
    );

RawPurged purgeOp(String id, String rawId, String hash) => RawPurged(
  id: id,
  deviceId: 'dev',
  recordedAt: t0.add(const Duration(minutes: 1)),
  rawId: rawId,
  payloadHash: hash,
);

void main() {
  late Directory dir;
  late File dbFile;
  late SqliteEventStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('flowledger_event_store_');
    dbFile = File('${dir.path}${Platform.pathSeparator}ledger.sqlite3');
    store = SqliteEventStore(file: dbFile);
  });

  tearDown(() async {
    await store.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('建立 schema、开启 WAL，并可在重复打开时保持不变', () async {
    expect(await store.version(), 0);
    await store.close();

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('PRAGMA journal_mode').single.values.single, 'wal');
    expect(
      db.select("PRAGMA table_info('schema_meta')").map((row) => row['name']),
      containsAll(['key', 'value']),
    );
    expect(
      db.select("PRAGMA table_info('event_batches')").map((row) => row['name']),
      containsAll([
        'id',
        'base_seq',
        'first_seq',
        'last_seq',
        'op_count',
        'format_version',
        'recorded_at',
      ]),
    );
    expect(
      db.select("PRAGMA table_info('events')").map((row) => row['name']),
      containsAll([
        'seq',
        'id',
        'batch_id',
        'kind',
        'device_id',
        'recorded_at',
        'format_version',
        'payload',
      ]),
    );
    final meta = {
      for (final row in db.select('SELECT key, value FROM schema_meta'))
        row['key']! as String: row['value']! as String,
    };
    expect(meta['schema_version'], '$sqliteSchemaVersion');
    expect(meta['storage_format_version'], '$sqliteStorageFormatVersion');
    expect(meta['migrated_from'], 'none');
    expect(meta['created_at'], isNotEmpty);
    expect(
      db
          .select("SELECT name FROM sqlite_master WHERE type = 'index'")
          .map((row) => row['name']),
      containsAll([
        'idx_events_kind',
        'idx_events_recorded_at',
        'idx_events_device_id',
      ]),
    );
    final createdAt = meta['created_at'];
    db.dispose();

    store = SqliteEventStore(file: dbFile);
    expect(await store.version(), 0);
    await store.close();
    final reopened = sqlite3.open(dbFile.path);
    addTearDown(reopened.dispose);
    expect(
      reopened
          .select("SELECT value FROM schema_meta WHERE key = 'created_at'")
          .single['value'],
      createdAt,
    );
    expect(
      reopened
          .select("SELECT value FROM schema_meta WHERE key = 'schema_version'")
          .single['value'],
      '$sqliteSchemaVersion',
    );
  });

  test('schema_version 1 原地升级到 2，保留全部事件', () async {
    await store.append([rawOp('a')], base: 0);
    await store.close();
    final db = sqlite3.open(dbFile.path);
    for (final table in const [
      'plan_settlement_path_nodes',
      'plan_node_closure',
      'plan_settlement_current',
      'plan_current',
      'txn_current',
      'projection_meta',
    ]) {
      db.execute('DROP TABLE $table');
    }
    db.execute(
      "UPDATE schema_meta SET value = '1' WHERE key = 'schema_version'",
    );
    db.dispose();

    store = SqliteEventStore(file: dbFile);
    expect(await store.version(), 1);
    expect((await store.readAll()).map((op) => op.id), ['a']);
    await store.close();
    final migrated = sqlite3.open(dbFile.path);
    addTearDown(migrated.dispose);
    expect(
      migrated
          .select("SELECT value FROM schema_meta WHERE key = 'schema_version'")
          .single['value'],
      '$sqliteSchemaVersion',
    );
    expect(
      migrated
          .select(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'txn_current'",
          )
          .single['name'],
      'txn_current',
    );
    store = SqliteEventStore(file: dbFile);
  });

  test('不兼容的 schema 版本明确失败且不覆盖元数据', () async {
    await store.close();
    final db = sqlite3.open(dbFile.path);
    db.execute('''
      CREATE TABLE schema_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    db.execute("INSERT INTO schema_meta VALUES ('schema_version', '999')");
    db.dispose();

    store = SqliteEventStore(file: dbFile);
    await expectLater(store.version(), throwsA(isA<StoreFailure>()));
    final inspect = sqlite3.open(dbFile.path);
    addTearDown(inspect.dispose);
    expect(
      inspect
          .select("SELECT value FROM schema_meta WHERE key = 'schema_version'")
          .single['value'],
      '999',
    );
  });

  test('append 保留批次和连续 seq，readAll 可往返 Op', () async {
    final result = await store.append([rawOp('a'), rawOp('b')], base: 0);
    expect(result, isA<AppendAccepted>());
    expect(await store.version(), 2);
    final reopened = SqliteEventStore(file: dbFile);
    addTearDown(reopened.close);
    final ops = await reopened.readAll();
    expect(ops.map((op) => op.id), ['a', 'b']);
    expect((ops.first as RawCaptured).payload, '消费 12.00 元');

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    final batch = db.select('SELECT * FROM event_batches').single;
    expect(batch['base_seq'], 0);
    expect(batch['first_seq'], 1);
    expect(batch['last_seq'], 2);
    expect(batch['op_count'], 2);
    final events = db.select(
      'SELECT seq, id, payload FROM events ORDER BY seq',
    );
    expect(events.map((row) => row['seq']), [1, 2]);
    expect(events.map((row) => row['id']), ['a', 'b']);
    expect(
      (jsonDecode(events.first['payload'] as String) as Map)['kind'],
      'rawCaptured',
    );
  });

  test('base 冲突拒绝，空 append 不产生批次', () async {
    await store.append([rawOp('a')], base: 0);
    final rejected = await store.append([rawOp('b')], base: 0);
    expect(rejected, isA<AppendRejected>());
    expect((rejected as AppendRejected).currentVersion, 1);

    final empty = await store.append(const [], base: 1);
    expect(empty, isA<AppendAccepted>());
    expect(await store.version(), 1);
    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('SELECT COUNT(*) AS n FROM event_batches').single['n'], 1);
  });

  test('批次内重复 event id 时整批回滚，不留下首批次之外的事件', () async {
    await store.append([rawOp('unique')], base: 0);
    await expectLater(
      store.append([rawOp('dup'), rawOp('dup')], base: 1),
      throwsA(isA<StoreFailure>()),
    );
    expect(await store.version(), 1);
    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('SELECT COUNT(*) AS n FROM events').single['n'], 1);
    expect(db.select('SELECT COUNT(*) AS n FROM event_batches').single['n'], 1);
  });

  test('跨批次重复 event id 整批回滚', () async {
    await store.append([rawOp('same')], base: 0);
    await expectLater(
      store.append([rawOp('same')], base: 1),
      throwsA(isA<StoreFailure>()),
    );
    expect(await store.version(), 1);
    expect((await store.readAll()).map((op) => op.id), ['same']);
  });

  test('数据库拒绝非法 JSON，语义损坏的 payload 读取时明确报错', () async {
    await store.append([rawOp('a')], base: 0);
    await store.close();
    final db = sqlite3.open(dbFile.path);
    expect(
      () => db.execute("UPDATE events SET payload = '{oops' WHERE id = 'a'"),
      throwsA(isA<SqliteException>()),
    );
    db.execute("UPDATE events SET payload = '{}' WHERE id = 'a'");
    db.dispose();

    store = SqliteEventStore(file: dbFile);
    await expectLater(store.readAll(), throwsA(isA<StoreFailure>()));
  });

  test('空库首次打开自动导入旧 JSONL，保留批次并改名为 migrated', () async {
    final legacyStore = FileStore(directory: dir);
    await legacyStore.append([rawOp('a'), rawOp('b')], base: 0);
    await legacyStore.append([rawOp('c')], base: 2);
    final legacy = File('${dir.path}${Platform.pathSeparator}op_log.jsonl');
    expect(await legacy.exists(), isTrue);

    expect(await store.version(), 3);
    final legacyOps = await legacyStore.readAll();
    expect(
      (await store.readAll()).map((op) => op.id),
      legacyOps.map((op) => op.id),
    );
    expect(await legacy.exists(), isFalse);
    expect(await File('${legacy.path}.migrated').exists(), isTrue);
    await store.close();

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('SELECT COUNT(*) AS n FROM event_batches').single['n'], 2);
    expect(db.select('SELECT COUNT(*) AS n FROM events').single['n'], 3);
    expect(
      db.select('SELECT seq FROM events ORDER BY seq').map((row) => row['seq']),
      [1, 2, 3],
    );
    store = SqliteEventStore(file: dbFile);
    expect(await store.version(), 3);
  });

  test('空 op_log 成功迁移为 0 条事件且不会再次导入', () async {
    final legacy = File('${dir.path}${Platform.pathSeparator}op_log.jsonl');
    await legacy.writeAsString('');
    expect(await store.version(), 0);
    expect(await legacy.exists(), isFalse);
    expect(await File('${legacy.path}.migrated').exists(), isTrue);
    await store.close();
    store = SqliteEventStore(file: dbFile);
    expect(await store.version(), 0);
  });

  test('损坏 op_log 导入失败时保留源文件和空数据库，不留下半批事件', () async {
    final legacy = File('${dir.path}${Platform.pathSeparator}op_log.jsonl');
    await legacy.writeAsString('{oops\n');
    await expectLater(store.version(), throwsA(isA<StoreFailure>()));
    expect(await legacy.exists(), isTrue);
    await store.close();

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('SELECT COUNT(*) AS n FROM events').single['n'], 0);
    expect(db.select('SELECT COUNT(*) AS n FROM event_batches').single['n'], 0);
  });

  test('FileStore 与 SqliteEventStore 对同一批 ops 的接口结果等价', () async {
    final ops = [rawOp('a'), rawOp('b', payload: '第二条')];
    final fileDir = await Directory('${dir.path}/file').create();
    final fileStore = FileStore(directory: fileDir);
    await fileStore.append(ops, base: 0);
    final isolatedSqlite = SqliteEventStore(
      file: File('${dir.path}/isolated.sqlite3'),
      legacyLogFile: File('${dir.path}/absent.jsonl'),
    );
    addTearDown(isolatedSqlite.close);
    final accepted = await isolatedSqlite.append(ops, base: 0);
    expect(accepted, isA<AppendAccepted>());

    expect(await isolatedSqlite.version(), await fileStore.version());
    final sqliteOps = await isolatedSqlite.readAll();
    final fileOps = await fileStore.readAll();
    expect(
      sqliteOps.map((op) => jsonEncode(op.toJson())).toList(),
      fileOps.map((op) => jsonEncode(op.toJson())).toList(),
    );
  });

  test('rewrite 只允许保留期脱敏，保持身份顺序并记录审计', () async {
    final raw = rawOp('raw');
    const rawHash = 'raw-hash';
    await store.append([raw], base: 0);
    await store.append([purgeOp('purge', 'raw', rawHash)], base: 1);

    final before = await store.readAll();
    final after = [
      for (final op in before)
        if (op is RawCaptured)
          op.copyWith(
            payload: '',
            meta: const {},
            purged: true,
            payloadHash: rawHash,
          )
        else
          op,
    ];
    await store.rewrite(after);

    final rewritten = await store.readAll();
    expect(rewritten, hasLength(before.length));
    expect(rewritten.map((op) => op.id), before.map((op) => op.id));
    final redacted = rewritten.whereType<RawCaptured>().single;
    expect(redacted.purged, isTrue);
    expect(redacted.payload, isEmpty);
    expect(redacted.payloadHash, rawHash);
    expect(await store.version(), 2);

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    final event = db.select("SELECT * FROM events WHERE id = 'raw'").single;
    expect(event['seq'], 1);
    expect(event['kind'], 'rawCaptured');
    expect(event['device_id'], 'dev');
    final audit = db.select('SELECT * FROM event_redactions').single;
    expect(audit['seq'], 1);
    expect(audit['old_payload_hash'], isNot(audit['new_payload_hash']));
  });

  test('普通非保留期改写被拒绝且原事件不变', () async {
    await store.append([rawOp('a')], base: 0);
    await expectLater(
      store.rewrite([rawOp('a', payload: '被业务改写')]),
      throwsA(isA<StoreFailure>()),
    );
    expect(
      (await store.readAll()).whereType<RawCaptured>().single.payload,
      '消费 12.00 元',
    );
  });
}
