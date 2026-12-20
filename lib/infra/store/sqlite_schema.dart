import 'package:sqlite3/sqlite3.dart';

import '../../ports/ledger_store.dart';

const int sqliteSchemaVersion = 2;
const int sqliteStorageFormatVersion = 1;

/// 初始化或迁移事件账本的物理 schema。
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
      _createProjectionV2(db);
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
      final storedVersion = int.tryParse(versions.single['value']! as String);
      switch (storedVersion) {
        case 1:
          _verifyBaseTables(db);
          _createProjectionV2(db);
          db.execute(
            "UPDATE schema_meta SET value = '$sqliteSchemaVersion' "
            "WHERE key = 'schema_version'",
          );
        case sqliteSchemaVersion:
          _verifyRequiredTables(db);
        default:
          throw StoreFailure(
            '不兼容的 SQLite schema_version：支持 1–$sqliteSchemaVersion，'
            '实际 ${versions.single['value']}',
          );
      }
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

void _createProjectionV2(Database db) {
  db.execute('''
    CREATE TABLE projection_meta (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      applied_op_seq INTEGER NOT NULL,
      projection_version INTEGER NOT NULL,
      status TEXT NOT NULL CHECK (status IN ('ready', 'rebuilding', 'invalid'))
    )
  ''');
  db.execute('''
    CREATE TABLE txn_current (
      id TEXT PRIMARY KEY,
      account_id TEXT,
      amount_cents INTEGER NOT NULL,
      direction TEXT NOT NULL,
      flow TEXT NOT NULL,
      status TEXT NOT NULL,
      occurred_at TEXT NOT NULL,
      recorded_at TEXT NOT NULL,
      lifecycle TEXT NOT NULL,
      deleted_at TEXT,
      survivor_txn_id TEXT
    )
  ''');
  db.execute('CREATE INDEX idx_txn_current_account ON txn_current(account_id)');
  db.execute(
    'CREATE INDEX idx_txn_current_occurred ON txn_current(occurred_at)',
  );
  db.execute(
    'CREATE INDEX idx_txn_current_lifecycle ON txn_current(lifecycle)',
  );
  db.execute('''
    CREATE TABLE plan_current (
      id TEXT PRIMARY KEY,
      parent_id TEXT,
      title TEXT NOT NULL,
      direction TEXT NOT NULL,
      amount_cents INTEGER NOT NULL,
      period_start TEXT NOT NULL,
      period_end TEXT NOT NULL,
      lifecycle TEXT NOT NULL,
      FOREIGN KEY (parent_id) REFERENCES plan_current(id)
        DEFERRABLE INITIALLY DEFERRED
    )
  ''');
  db.execute('CREATE INDEX idx_plan_current_parent ON plan_current(parent_id)');
  db.execute(
    'CREATE INDEX idx_plan_current_period ON plan_current(period_start, period_end)',
  );
  db.execute(
    'CREATE INDEX idx_plan_current_lifecycle ON plan_current(lifecycle)',
  );
  db.execute('''
    CREATE TABLE plan_settlement_current (
      id TEXT PRIMARY KEY,
      plan_id TEXT NOT NULL,
      txn_id TEXT NOT NULL,
      amount_cents INTEGER NOT NULL,
      kind TEXT NOT NULL,
      occurred_at TEXT NOT NULL,
      recorded_at TEXT NOT NULL,
      status TEXT NOT NULL,
      FOREIGN KEY (plan_id) REFERENCES plan_current(id),
      FOREIGN KEY (txn_id) REFERENCES txn_current(id)
    )
  ''');
  db.execute(
    'CREATE INDEX idx_plan_settlement_plan ON plan_settlement_current(plan_id)',
  );
  db.execute(
    'CREATE INDEX idx_plan_settlement_txn ON plan_settlement_current(txn_id)',
  );
  db.execute(
    'CREATE INDEX idx_plan_settlement_status ON plan_settlement_current(status)',
  );
  db.execute('''
    CREATE TABLE plan_node_closure (
      ancestor_id TEXT NOT NULL,
      descendant_id TEXT NOT NULL,
      depth INTEGER NOT NULL,
      PRIMARY KEY (ancestor_id, descendant_id),
      FOREIGN KEY (ancestor_id) REFERENCES plan_current(id),
      FOREIGN KEY (descendant_id) REFERENCES plan_current(id)
    )
  ''');
  db.execute('''
    CREATE INDEX idx_plan_closure_descendant
    ON plan_node_closure(descendant_id, depth)
  ''');
  db.execute('''
    CREATE TABLE plan_settlement_path_nodes (
      settlement_id TEXT NOT NULL,
      node_id TEXT NOT NULL,
      position INTEGER NOT NULL,
      PRIMARY KEY (settlement_id, node_id),
      UNIQUE (settlement_id, position),
      FOREIGN KEY (settlement_id) REFERENCES plan_settlement_current(id)
    )
  ''');
  db.execute('''
    CREATE INDEX idx_settlement_path_node
    ON plan_settlement_path_nodes(node_id)
  ''');
}

void _verifyBaseTables(Database db) {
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
    'projection_meta',
    'txn_current',
    'plan_current',
    'plan_settlement_current',
    'plan_node_closure',
    'plan_settlement_path_nodes',
  }) {
    if (!names.contains(required)) {
      throw StoreFailure('SQLite schema 不完整：缺少 $required');
    }
  }
}
