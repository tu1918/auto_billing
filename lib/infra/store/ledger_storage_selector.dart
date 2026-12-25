import 'dart:io';

import '../../domain/model/op.dart';
import '../../ports/ledger_store.dart';
import '../../ports/projection_store.dart';
import 'file_store.dart';
import 'sqlite_event_store.dart';

enum LedgerStorageBackend { sqlite, legacyReadOnly }

final class LedgerStorageSelection {
  const LedgerStorageSelection({
    required this.store,
    required this.backend,
    required this.migratedFromJsonl,
    this.projectionStore,
    this.migrationFailure,
  });

  final LedgerStore store;
  final LedgerStorageBackend backend;
  final bool migratedFromJsonl;
  final ProjectionStore? projectionStore;
  final String? migrationFailure;

  bool get isReadOnly => backend == LedgerStorageBackend.legacyReadOnly;

  String get description => switch (backend) {
    LedgerStorageBackend.sqlite => 'sqlite:ledger.sqlite3',
    LedgerStorageBackend.legacyReadOnly => 'file-read-only:op_log.jsonl',
  };
}

/// 同一进程只选出、也只允许一个权威存储。
///
/// 有合法旧日志且 SQLite 尚为空时先完成迁移；SQLite 不可用时只允许读取旧
/// 日志，任何写入都被阻断，避免迁移失败后继续生成无法追踪的新事实。
Future<LedgerStorageSelection> selectLedgerStorage(
  Directory ledgerDirectory, {
  DateTime Function()? clock,
}) async {
  await ledgerDirectory.create(recursive: true);
  final dbFile = File(
    '${ledgerDirectory.path}${Platform.pathSeparator}ledger.sqlite3',
  );
  final legacyFile = File(
    '${ledgerDirectory.path}${Platform.pathSeparator}op_log.jsonl',
  );
  final hadLegacyLog = await legacyFile.exists();
  try {
    final sqlite = SqliteEventStore(
      file: dbFile,
      legacyLogFile: legacyFile,
      clock: clock,
    );
    await sqlite.version();
    return LedgerStorageSelection(
      store: sqlite,
      backend: LedgerStorageBackend.sqlite,
      migratedFromJsonl:
          hadLegacyLog &&
          !await legacyFile.exists() &&
          await File('${legacyFile.path}.migrated').exists(),
      projectionStore: sqlite,
    );
  } on StoreFailure catch (error) {
    if (!hadLegacyLog) rethrow;
    final fallback = FileStore(directory: ledgerDirectory);
    try {
      await fallback.readAll();
      await fallback.version();
    } on Object catch (fallbackError) {
      throw StoreFailure(
        'SQLite 账本不可用（${error.message}），旧 op_log 也无法读取：'
        '$fallbackError',
      );
    }
    return LedgerStorageSelection(
      store: _MigrationBlockedLedgerStore(fallback),
      backend: LedgerStorageBackend.legacyReadOnly,
      migratedFromJsonl: false,
      migrationFailure: error.message,
    );
  }
}

final class _MigrationBlockedLedgerStore implements LedgerStore {
  const _MigrationBlockedLedgerStore(this._delegate);

  final LedgerStore _delegate;

  @override
  Future<int> version() => _delegate.version();

  @override
  Future<List<Op>> readAll() => _delegate.readAll();

  @override
  Future<AppendResult> append(List<Op> ops, {required int base}) async {
    throw const StoreFailure('账本迁移未完成，已禁止写入 SQLite 或旧 op_log');
  }

  @override
  Future<void> rewrite(List<Op> ops) async {
    throw const StoreFailure('账本迁移未完成，已禁止改写旧 op_log');
  }
}
