import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_funding.dart';
import '../../domain/projection/ledger_projection.dart';
import '../../ports/ledger_store.dart';
import '../../ports/projection_store.dart';
import 'file_store.dart';
import 'op_log_importer.dart';
import 'sqlite_projection_writer.dart';
import 'sqlite_schema.dart';

/// 单 SQLite 账本存储：权威事件与正规化核心投影位于同一个
/// `ledger.sqlite3`。普通业务写入只追加事件；核心投影可丢弃重建，过渡期
/// 保留期脱敏才会经过受控 [rewrite]。
final class SqliteEventStore implements LedgerStore, ProjectionStore {
  SqliteEventStore({
    required File file,
    File? legacyLogFile,
    DateTime Function()? clock,
  }) : _file = file,
       _legacyLogFile =
           legacyLogFile ??
           File('${file.parent.path}${Platform.pathSeparator}op_log.jsonl'),
       _clock = clock ?? DateTime.now;

  final File _file;
  final File _legacyLogFile;
  final DateTime Function() _clock;
  final SqliteProjectionWriter _projectionWriter =
      const SqliteProjectionWriter();

  Future<Database>? _opening;
  Future<void>? _loading;
  List<Op> _ops = const [];
  int _version = 0;

  Future<Database> _open() => _opening ??= _openNow();

  Future<Database> _openNow() async {
    await _file.parent.create(recursive: true);
    Database? db;
    try {
      db = sqlite3.open(_file.path);
      ensureSqliteLedgerSchema(db, clock: _clock);
      return db;
    } on StoreFailure {
      db?.dispose();
      rethrow;
    } on Object catch (error) {
      db?.dispose();
      throw StoreFailure('SQLite 账本打开失败：$error');
    }
  }

  Future<void> _ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    final db = await _open();
    await _importLegacyIfNeeded(db);
    _verifyStoredLedger(db);
    final rows = db.select('SELECT payload FROM events ORDER BY seq');
    final ops = <Op>[];
    for (final row in rows) {
      final payload = row['payload']! as String;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is! Map<String, Object?>) {
          throw const FormatException('事件 payload 不是对象');
        }
        ops.add(Op.fromJson(decoded));
      } on Object catch (error) {
        throw StoreFailure('SQLite 事件 payload 无效：$error');
      }
    }
    _ops = List.unmodifiable(ops);
    _version = _ops.length;
  }

  Future<void> _importLegacyIfNeeded(Database db) async {
    final eventCount =
        db.select('SELECT COUNT(*) AS n FROM events').single['n']! as int;
    if (eventCount > 0 || !await _legacyLogFile.exists()) return;

    final imported = await OpLogImporter().read(_legacyLogFile);
    db.execute('BEGIN IMMEDIATE');
    try {
      final current =
          db
                  .select('SELECT COALESCE(MAX(seq), 0) AS seq FROM events')
                  .single['seq']!
              as int;
      if (current != 0) {
        db.execute('ROLLBACK');
        return;
      }
      var nextSeq = 1;
      final insertBatch = db.prepare('''
        INSERT INTO event_batches(
          id, base_seq, first_seq, last_seq, op_count, format_version, recorded_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''');
      final insertEvent = db.prepare('''
        INSERT INTO events(
          seq, id, batch_id, kind, device_id, recorded_at, format_version, payload
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''');
      for (var index = 0; index < imported.batches.length; index++) {
        final batch = imported.batches[index];
        if (batch.ops.isEmpty) continue;
        if (batch.base + 1 != nextSeq) {
          throw StoreFailure(
            'op_log 批次 base 不连续：期望 ${nextSeq - 1}，实际 ${batch.base}',
          );
        }
        final firstSeq = nextSeq;
        final lastSeq = firstSeq + batch.ops.length - 1;
        final batchId = 'jsonl:$index:$firstSeq:${batch.ops.first.id}';
        insertBatch.execute([
          batchId,
          batch.base,
          firstSeq,
          lastSeq,
          batch.ops.length,
          batch.formatVersion,
          batch.ops.last.recordedAt.toIso8601String(),
        ]);
        for (final op in batch.ops) {
          insertEvent.execute([
            nextSeq++,
            op.id,
            batchId,
            op.kind.name,
            op.deviceId,
            op.recordedAt.toIso8601String(),
            opFormatVersion,
            jsonEncode(op.toJson()),
          ]);
        }
      }
      if (nextSeq - 1 != imported.opCount) {
        throw StoreFailure(
          'op_log 导入数量不一致：期望 ${imported.opCount}，实际 ${nextSeq - 1}',
        );
      }
      db.execute(
        "UPDATE schema_meta SET value = 'jsonl' WHERE key = 'migrated_from'",
      );
      db.execute('COMMIT');
    } on Object catch (error) {
      db.execute('ROLLBACK');
      if (error is StoreFailure) rethrow;
      throw StoreFailure('op_log 导入 SQLite 失败：$error');
    }

    final migrated = File('${_legacyLogFile.path}.migrated');
    if (!await migrated.exists()) {
      await _legacyLogFile.rename(migrated.path);
    }
  }

  void _verifyStoredLedger(Database db) {
    final eventRows = db.select(
      'SELECT seq, format_version FROM events ORDER BY seq',
    );
    for (var index = 0; index < eventRows.length; index++) {
      final row = eventRows[index];
      if (row['seq'] != index + 1) {
        throw StoreFailure('SQLite 事件 seq 不连续');
      }
      if (row['format_version'] != opFormatVersion) {
        throw StoreFailure('不支持的 SQLite 事件格式版本：${row['format_version']}');
      }
    }
    final orphan =
        db.select('''
      SELECT COUNT(*) AS n
      FROM events e
      LEFT JOIN event_batches b ON b.id = e.batch_id
      WHERE b.id IS NULL
    ''').single['n']!
            as int;
    if (orphan != 0) throw const StoreFailure('SQLite 存在未归属批次的事件');
    final batches = db.select('''
      SELECT
        b.base_seq, b.first_seq, b.last_seq, b.op_count, b.format_version,
        COUNT(e.seq) AS actual_count,
        MIN(e.seq) AS min_seq,
        MAX(e.seq) AS max_seq
      FROM event_batches b
      LEFT JOIN events e ON e.batch_id = b.id
      GROUP BY b.id
    ''');
    for (final row in batches) {
      if (row['format_version'] != opLogFormatVersion) {
        throw StoreFailure('不支持的 SQLite 事件批次格式版本：${row['format_version']}');
      }
      if (row['first_seq'] != (row['base_seq']! as int) + 1 ||
          (row['last_seq']! as int) - (row['first_seq']! as int) + 1 !=
              row['op_count']) {
        throw const StoreFailure('SQLite 事件批次边界不正确');
      }
      final count = row['actual_count']! as int;
      if (count != row['op_count']) {
        throw const StoreFailure('SQLite 事件批次数量与事件行不一致');
      }
      if (count > 0 &&
          (row['min_seq'] != row['first_seq'] ||
              row['max_seq'] != row['last_seq'])) {
        throw const StoreFailure('SQLite 事件批次边界与事件 seq 不一致');
      }
    }
  }

  @override
  Future<int> version() async {
    await _ensureLoaded();
    return _version;
  }

  @override
  Future<List<Op>> readAll() async {
    await _ensureLoaded();
    return _ops;
  }

  @override
  Future<AppendResult> append(List<Op> ops, {required int base}) async {
    await _ensureLoaded();
    final db = await _open();
    db.execute('BEGIN IMMEDIATE');
    try {
      final current =
          db
                  .select('SELECT COALESCE(MAX(seq), 0) AS seq FROM events')
                  .single['seq']!
              as int;
      if (current != base) {
        db.execute('ROLLBACK');
        return AppendRejected(current);
      }
      if (ops.isEmpty) {
        db.execute('ROLLBACK');
        return AppendAccepted(
          AppendOutcome(version: _version, opIds: const []),
        );
      }

      final firstSeq = base + 1;
      final lastSeq = base + ops.length;
      final batchId = 'batch:$firstSeq:${ops.first.id}';
      db
          .prepare('''
        INSERT INTO event_batches(
          id, base_seq, first_seq, last_seq, op_count, format_version, recorded_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''')
          .execute([
            batchId,
            base,
            firstSeq,
            lastSeq,
            ops.length,
            opFormatVersion,
            ops.last.recordedAt.toIso8601String(),
          ]);
      final insertEvent = db.prepare('''
        INSERT INTO events(
          seq, id, batch_id, kind, device_id, recorded_at, format_version, payload
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''');
      for (var index = 0; index < ops.length; index++) {
        final op = ops[index];
        final seq = firstSeq + index;
        insertEvent.execute([
          seq,
          op.id,
          batchId,
          op.kind.name,
          op.deviceId,
          op.recordedAt.toIso8601String(),
          opFormatVersion,
          jsonEncode(op.toJson()),
        ]);
      }
      db.execute('COMMIT');
      _ops = List.unmodifiable([..._ops, ...ops]);
      _version += ops.length;
      return AppendAccepted(
        AppendOutcome(
          version: _version,
          opIds: List.unmodifiable(ops.map((op) => op.id)),
        ),
      );
    } on Object catch (error) {
      db.execute('ROLLBACK');
      if (error is StoreFailure) rethrow;
      throw StoreFailure('SQLite 事件写入失败：$error');
    }
  }

  @override
  Future<void> rewrite(List<Op> ops) async {
    await _ensureLoaded();
    if (ops.length != _version) {
      throw StoreFailure('重写后的 op 数量必须与原账本一致：期望 $_version，实际 ${ops.length}');
    }
    final db = await _open();
    final rows = db.select('''
      SELECT seq, id, kind, device_id, recorded_at, payload
      FROM events ORDER BY seq
    ''');
    if (rows.length != ops.length) {
      throw const StoreFailure('SQLite 事件数量与内存版本不一致');
    }

    final purgedHashes = <String, Set<String>>{};
    for (final op in _ops.whereType<RawPurged>()) {
      purgedHashes.putIfAbsent(op.rawId, () => <String>{}).add(op.payloadHash);
    }

    db.execute('BEGIN IMMEDIATE');
    try {
      final updateEvent = db.prepare(
        'UPDATE events SET payload = ? WHERE seq = ?',
      );
      final insertAudit = db.prepare('''
        INSERT INTO event_redactions(
          seq, reason, performed_at, old_payload_hash, new_payload_hash
        ) VALUES (?, ?, ?, ?, ?)
      ''');
      var changed = 0;
      for (var index = 0; index < ops.length; index++) {
        final row = rows[index];
        final replacement = ops[index];
        final seq = row['seq']! as int;
        if (replacement.id != row['id'] ||
            replacement.kind.name != row['kind'] ||
            replacement.deviceId != row['device_id']) {
          throw StoreFailure('rewrite 不得修改事件身份或元数据（seq $seq）');
        }
        final recordedAt = DateTime.parse(row['recorded_at']! as String);
        if (!_sameInstant(recordedAt, replacement.recordedAt)) {
          throw StoreFailure('rewrite 不得修改事件时间（seq $seq）');
        }
        final oldPayload = row['payload']! as String;
        final newPayload = jsonEncode(replacement.toJson());
        if (oldPayload == newPayload) continue;

        final original = _ops[index];
        if (original is! RawCaptured || replacement is! RawCaptured) {
          throw StoreFailure('rewrite 只允许脱敏 RawCaptured（seq $seq）');
        }
        if (!_sameInstant(original.occurredAt, replacement.occurredAt) ||
            original.source != replacement.source) {
          throw StoreFailure('rewrite 不得修改采集事件来源或发生时间（seq $seq）');
        }
        final hash = replacement.payloadHash;
        if (!replacement.purged ||
            replacement.payload.isNotEmpty ||
            replacement.meta.isNotEmpty ||
            hash == null ||
            !(purgedHashes[original.id]?.contains(hash) ?? false)) {
          throw StoreFailure('rewrite 不接受非保留期脱敏变更（seq $seq）');
        }

        updateEvent.execute([newPayload, seq]);
        insertAudit.execute([
          seq,
          'legacy_raw_retention_redaction',
          _clock().toUtc().toIso8601String(),
          sha256.convert(utf8.encode(oldPayload)).toString(),
          sha256.convert(utf8.encode(newPayload)).toString(),
        ]);
        changed++;
      }
      if (changed == 0) {
        db.execute('ROLLBACK');
        return;
      }
      db.execute('COMMIT');
      _ops = List.unmodifiable(ops);
    } on Object catch (error) {
      db.execute('ROLLBACK');
      if (error is StoreFailure) rethrow;
      throw StoreFailure('SQLite 事件受控重写失败：$error');
    }
  }

  @override
  Future<LedgerStateProjection?> load() async {
    await _ensureLoaded();
    final db = await _open();
    final metaRows = db.select(
      'SELECT applied_op_seq, projection_version, status '
      'FROM projection_meta WHERE singleton = 1',
    );
    if (metaRows.isEmpty) return null;
    final meta = metaRows.single;
    final appliedOpSeq = meta['applied_op_seq']! as int;
    final projectionVersion = meta['projection_version']! as int;
    final status = meta['status']! as String;
    final maxEventSeq =
        db
                .select('SELECT COALESCE(MAX(seq), 0) AS seq FROM events')
                .single['seq']!
            as int;
    if (status != 'ready' ||
        projectionVersion != LedgerStateProjection.projectionVersion ||
        appliedOpSeq != maxEventSeq) {
      db.execute(
        "UPDATE projection_meta SET status = 'invalid' WHERE singleton = 1",
      );
      return null;
    }

    try {
      final paths = <String, List<String>>{};
      for (final row in db.select('''
        SELECT settlement_id, node_id
        FROM plan_settlement_path_nodes
        ORDER BY settlement_id, position
      ''')) {
        paths
            .putIfAbsent(row['settlement_id']! as String, () => <String>[])
            .add(row['node_id']! as String);
      }
      final txns = <ProjectedTxn>[];
      for (final row in db.select('SELECT * FROM txn_current')) {
        txns.add(
          ProjectedTxn(
            id: row['id']! as String,
            accountId: row['account_id'] as String?,
            amountCents: row['amount_cents']! as int,
            direction: Direction.values.byName(row['direction']! as String),
            flow: FlowKind.values.byName(row['flow']! as String),
            status: TxnStatus.values.byName(row['status']! as String),
            occurredAt: DateTime.parse(row['occurred_at']! as String),
            recordedAt: DateTime.parse(row['recorded_at']! as String),
            lifecycle: ProjectionEntityStatus.values.byName(
              row['lifecycle']! as String,
            ),
            deletedAt: switch (row['deleted_at']) {
              final String value => DateTime.parse(value),
              _ => null,
            },
            survivorTxnId: row['survivor_txn_id'] as String?,
          ),
        );
      }
      final plans = <ProjectedPlan>[];
      for (final row in db.select('SELECT * FROM plan_current')) {
        plans.add(
          ProjectedPlan(
            id: row['id']! as String,
            parentId: row['parent_id'] as String?,
            title: row['title']! as String,
            direction: PlanBudgetDirection.values.byName(
              row['direction']! as String,
            ),
            amountCents: row['amount_cents']! as int,
            periodStart: DateTime.parse(row['period_start']! as String),
            periodEnd: switch (row['period_end']) {
              final String value => DateTime.parse(value),
              _ => null,
            },
            lifecycle: ProjectionEntityStatus.values.byName(
              row['lifecycle']! as String,
            ),
          ),
        );
      }
      final settlements = <ProjectedPlanSettlement>[];
      for (final row in db.select('SELECT * FROM plan_settlement_current')) {
        final id = row['id']! as String;
        settlements.add(
          ProjectedPlanSettlement(
            id: id,
            nodeId: row['plan_id']! as String,
            txnId: row['txn_id']! as String,
            amountCents: row['amount_cents']! as int,
            kind: PlanSettlementKind.values.byName(row['kind']! as String),
            occurredAt: DateTime.parse(row['occurred_at']! as String),
            recordedAt: DateTime.parse(row['recorded_at']! as String),
            status: ProjectionEntityStatus.values.byName(
              row['status']! as String,
            ),
            path: List.unmodifiable(paths[id] ?? const <String>[]),
          ),
        );
      }
      return LedgerStateProjection.fromParts(
        txns: txns,
        plans: plans,
        settlements: settlements,
        metadata: ProjectionMetadata(
          appliedOpSeq: appliedOpSeq,
          projectionVersion: projectionVersion,
        ),
      );
    } on Object {
      db.execute(
        "UPDATE projection_meta SET status = 'invalid' WHERE singleton = 1",
      );
      return null;
    }
  }

  @override
  Future<void> save(LedgerStateProjection projection) async {
    await _ensureLoaded();
    if (projection.metadata.appliedOpSeq != _version) {
      throw StoreFailure(
        '投影 appliedOpSeq 与权威事件不一致：期望 $_version，'
        '实际 ${projection.metadata.appliedOpSeq}',
      );
    }
    final db = await _open();
    db.execute('BEGIN IMMEDIATE');
    try {
      _projectionWriter.replace(db, projection);
      db.execute('COMMIT');
    } on Object catch (error) {
      db.execute('ROLLBACK');
      if (error is StoreFailure) rethrow;
      throw StoreFailure('SQLite 投影写入失败：$error');
    }
  }

  @override
  Future<void> clear() async {
    await _ensureLoaded();
    final db = await _open();
    db.execute('BEGIN IMMEDIATE');
    try {
      for (final table in const [
        'plan_settlement_path_nodes',
        'plan_node_closure',
        'plan_settlement_current',
        'plan_current',
        'txn_current',
        'projection_meta',
      ]) {
        db.execute('DELETE FROM $table');
      }
      db.execute('COMMIT');
    } on Object catch (error) {
      db.execute('ROLLBACK');
      throw StoreFailure('SQLite 投影清除失败：$error');
    }
  }

  /// 以兼容旧格式的 JSONL 导出当前权威事件，并保留原批次边界。
  ///
  /// Phase 1 尚未拆出 raw_payloads，因此这里直接导出事件 payload；Phase 4
  /// 完成后由原文存储补充未清理内容。
  Future<String> exportJsonl() async {
    await _ensureLoaded();
    final db = await _open();
    final batches = db.select('''
      SELECT id, base_seq, format_version
      FROM event_batches ORDER BY first_seq
    ''');
    final lines = <String>[];
    final selectEvents = db.prepare(
      'SELECT payload FROM events WHERE batch_id = ? ORDER BY seq',
    );
    for (final batch in batches) {
      final ops = <Object?>[];
      for (final row in selectEvents.select([batch['id']])) {
        ops.add(jsonDecode(row['payload']! as String));
      }
      lines.add(
        jsonEncode({
          'format': batch['format_version'],
          'base': batch['base_seq'],
          'ops': ops,
        }),
      );
    }
    return lines.isEmpty ? '' : '${lines.join('\n')}\n';
  }

  Future<void> close() async {
    final opening = _opening;
    if (opening != null) {
      try {
        final db = await opening;
        db.dispose();
      } on Object {
        // 打开失败时无需再释放。
      }
    }
    _opening = null;
    _loading = null;
    _ops = const [];
    _version = 0;
  }
}

bool _sameInstant(DateTime? left, DateTime? right) {
  if (left == null || right == null) return left == right;
  return left.toUtc().microsecondsSinceEpoch ==
      right.toUtc().microsecondsSinceEpoch;
}
