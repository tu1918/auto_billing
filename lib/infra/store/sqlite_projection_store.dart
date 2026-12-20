import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../domain/projection/ledger_projection.dart';
import '../../ports/projection_store.dart';

/// 旧版 JSON 快照投影实现，保留给兼容迁移测试；运行时 bootstrap 已改用
/// `ledger.sqlite3` 中的正规化投影表。
///
/// 这里保存的是可丢弃读模型；权威事实仍只在 `op_log`。投影版本不匹配时
/// 返回空，由 LedgerSession 用事件日志重建。
final class SqliteProjectionStore implements ProjectionStore {
  SqliteProjectionStore({required this._file});

  final File _file;
  Database? _db;
  Future<Database>? _opening;

  Future<Database> _open() => _opening ??= _openNow();

  Future<Database> _openNow() async {
    await _file.parent.create(recursive: true);
    final db = sqlite3.open(_file.path);
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('''
      CREATE TABLE IF NOT EXISTS projection_meta (
        singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
        applied_op_seq INTEGER NOT NULL,
        projection_version INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS projected_txns (
        id TEXT PRIMARY KEY,
        payload TEXT NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS projected_plans (
        id TEXT PRIMARY KEY,
        payload TEXT NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS projected_settlements (
        id TEXT PRIMARY KEY,
        payload TEXT NOT NULL
      )
    ''');
    return db;
  }

  @override
  Future<LedgerStateProjection?> load() async {
    final db = await _open();
    final meta = db.select(
      'SELECT applied_op_seq, projection_version FROM projection_meta WHERE singleton = 1',
    );
    if (meta.isEmpty) return null;
    final metadata = ProjectionMetadata(
      appliedOpSeq: meta.first['applied_op_seq']! as int,
      projectionVersion: meta.first['projection_version']! as int,
    );
    if (metadata.projectionVersion != LedgerStateProjection.projectionVersion) {
      return null;
    }
    Map<String, ProjectedTxn> txns = {};
    Map<String, ProjectedPlan> plans = {};
    Map<String, ProjectedPlanSettlement> settlements = {};
    for (final row in db.select('SELECT payload FROM projected_txns')) {
      final value = jsonDecode(row['payload']! as String) as Map<String, Object?>;
      txns[value['id']! as String] = ProjectedTxn.fromJson(value);
    }
    for (final row in db.select('SELECT payload FROM projected_plans')) {
      final value = jsonDecode(row['payload']! as String) as Map<String, Object?>;
      plans[value['id']! as String] = ProjectedPlan.fromJson(value);
    }
    for (final row in db.select('SELECT payload FROM projected_settlements')) {
      final value = jsonDecode(row['payload']! as String) as Map<String, Object?>;
      settlements[value['id']! as String] = ProjectedPlanSettlement.fromJson(value);
    }
    return LedgerStateProjection.fromParts(
      metadata: metadata,
      txns: txns.values,
      plans: plans.values,
      settlements: settlements.values,
    );
  }

  @override
  Future<void> save(LedgerStateProjection projection) async {
    final db = await _open();
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('DELETE FROM projected_txns');
      db.execute('DELETE FROM projected_plans');
      db.execute('DELETE FROM projected_settlements');
      db.execute('DELETE FROM projection_meta');

      final insertTxn = db.prepare(
        'INSERT INTO projected_txns(id, payload) VALUES (?, ?)',
      );
      for (final txn in projection.txns) {
        insertTxn.execute([txn.id, jsonEncode(txn.toJson())]);
      }
      final insertPlan = db.prepare(
        'INSERT INTO projected_plans(id, payload) VALUES (?, ?)',
      );
      for (final plan in projection.plans) {
        insertPlan.execute([plan.id, jsonEncode(plan.toJson())]);
      }
      final insertSettlement = db.prepare(
        'INSERT INTO projected_settlements(id, payload) VALUES (?, ?)',
      );
      for (final settlement in projection.settlements) {
        insertSettlement.execute([
          settlement.id,
          jsonEncode(settlement.toJson()),
        ]);
      }
      db.execute('''
        INSERT INTO projection_meta(singleton, applied_op_seq, projection_version)
        VALUES (1, ?, ?)
      ''', [projection.metadata.appliedOpSeq, projection.metadata.projectionVersion]);
      db.execute('COMMIT');
    } on Object {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> clear() async {
    final db = await _open();
    db.execute('BEGIN IMMEDIATE');
    try {
      for (final table in [
        'projected_txns',
        'projected_plans',
        'projected_settlements',
        'projection_meta',
      ]) {
        db.execute('DELETE FROM $table');
      }
      db.execute('COMMIT');
    } on Object {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    _opening = null;
    db?.close();
  }
}
