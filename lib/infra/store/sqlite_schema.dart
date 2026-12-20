import 'package:sqlite3/sqlite3.dart';

import '../../ports/ledger_store.dart';

const int sqliteSchemaVersion = 1;
const int sqliteStorageFormatVersion = 1;

/// 初始化或校验事件账本的物理 schema。
///
/// 这里只迁移物理结构，不解释业务投影版本。未知版本或残缺 schema 一律失败
/// 关闭，避免在无法确定结构时继续写入。
void ensureSqliteLedgerSchema(
  Database db, {
  DateTime Function()? clock,
  String migratedFrom = 'none',
}) {
  db.execute('PRAGMA journal_mode = WAL');
  db.execute('PRAGMA foreign_keys = ON');

  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('''
      CREATE TABLE IF NOT EXISTS schema_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    final versions = db.select(
      "SELECT value FROM schema_meta WHERE key = 'schema_version'",
    );
    if (versions.isEmpty) {
      final otherMeta = db.select('SELECT COUNT(*) AS n FROM schema_meta');
      final count = otherMeta.single['n']! as int;
      if (count != 0) {
        throw const StoreFailure('SQLite schema_meta 缺少 schema_version');
      }
      _createLedgerV1(db);
      final createdAt = (clock?.call() ?? DateTime.now())
          .toUtc()
          .toIso8601String();
      final insert = db.prepare(
        'INSERT INTO schema_meta(key, value) VALUES (?, ?)',
      );
      for (final entry in <String, String>{
        'schema_version': '$sqliteSchemaVersion',
        'storage_format_version': '$sqliteStorageFormatVersion',
        'created_at': createdAt,
        'migrated_from': migratedFrom,
      }.entries) {
        insert.execute([entry.key, entry.value]);
      }
    } else {
      final version = int.tryParse(versions.single['value']! as String);
      if (version != sqliteSchemaVersion) {
        throw StoreFailure(
          '不兼容的 SQLite schema_version：期望 $sqliteSchemaVersion，'
          '实际 ${versions.single['value']}',
        );
      }
      _verifyRequiredTables(db);
      final storageFormat = db.select(
        "SELECT value FROM schema_meta WHERE key = 'storage_format_version'",
      );
      if (storageFormat.isEmpty ||
          int.tryParse(storageFormat.single['value']! as String) !=
              sqliteStorageFormatVersion) {
        throw StoreFailure(
          '不兼容的 SQLite storage_format_version：期望 '
          '$sqliteStorageFormatVersion，实际 '
          '${storageFormat.isEmpty ? '缺失' : storageFormat.single['value']}',
        );
      }
    }
    db.execute('COMMIT');
  } on Object {
    db.execute('ROLLBACK');
    rethrow;
  }
}

void _createLedgerV1(Database db) {
  db.execute('''
    CREATE TABLE event_batches (
      id TEXT PRIMARY KEY,
      base_seq INTEGER NOT NULL,
      first_seq INTEGER NOT NULL,
      last_seq INTEGER NOT NULL,
      op_count INTEGER NOT NULL,
      format_version INTEGER NOT NULL,
      recorded_at TEXT NOT NULL,
      CHECK (last_seq - first_seq + 1 = op_count),
      CHECK (first_seq = base_seq + 1)
    )
  ''');
  db.execute('''
    CREATE TABLE events (
      seq INTEGER PRIMARY KEY,
      id TEXT NOT NULL UNIQUE,
      batch_id TEXT NOT NULL REFERENCES event_batches(id),
      kind TEXT NOT NULL,
      device_id TEXT NOT NULL,
      recorded_at TEXT NOT NULL,
      format_version INTEGER NOT NULL,
      payload TEXT NOT NULL CHECK (json_valid(payload))
    )
  ''');
  db.execute('CREATE INDEX idx_events_kind ON events(kind)');
  db.execute('CREATE INDEX idx_events_recorded_at ON events(recorded_at)');
  db.execute('CREATE INDEX idx_events_device_id ON events(device_id)');
  db.execute('''
    CREATE TABLE event_redactions (
      seq INTEGER PRIMARY KEY,
      reason TEXT NOT NULL,
      performed_at TEXT NOT NULL,
      old_payload_hash TEXT NOT NULL,
      new_payload_hash TEXT NOT NULL
    )
  ''');
}

void _verifyRequiredTables(Database db) {
  final names = db
      .select("SELECT name FROM sqlite_master WHERE type = 'table'")
      .map((row) => row['name']! as String)
      .toSet();
  for (final required in const {
    'schema_meta',
    'event_batches',
    'events',
    'event_redactions',
  }) {
    if (!names.contains(required)) {
      throw StoreFailure('SQLite schema 不完整：缺少 $required');
    }
  }
}
