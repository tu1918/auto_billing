import 'dart:io';

import '../../ports/ledger_store.dart';
import '../../ports/local_data.dart';
import '../../ports/secure_store.dart';
import '../store/sqlite_event_store.dart';

/// 本机数据导出与清除。
///
/// 清除范围是整个应用私有目录（账本、采集队列、诊断、账单、适配文件、
/// 偏好与同意标记）以及系统加密存储里的邮箱凭据；不碰应用外的文件。
final class FileLocalData implements LocalData {
  FileLocalData({
    required this.support,
    required this.secure,
    this.ledgerStore,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Directory support;
  final SecureStore secure;
  final LedgerStore? ledgerStore;
  final DateTime Function() _clock;
  @override
  Future<String> exportLedger() async {
    final ledger = File(
      '${support.path}${Platform.pathSeparator}ledger'
      '${Platform.pathSeparator}op_log.jsonl',
    );
    final exports = Directory(
      '${support.path}${Platform.pathSeparator}exports',
    );
    await exports.create(recursive: true);
    final at = _clock();
    final stamp =
        '${at.year.toString().padLeft(4, '0')}'
        '${at.month.toString().padLeft(2, '0')}'
        '${at.day.toString().padLeft(2, '0')}-'
        '${at.hour.toString().padLeft(2, '0')}'
        '${at.minute.toString().padLeft(2, '0')}'
        '${at.second.toString().padLeft(2, '0')}';
    final target = File(
      '${exports.path}${Platform.pathSeparator}ledger-export-$stamp.jsonl',
    );
    final store = ledgerStore;
    if (store is SqliteEventStore) {
      await target.writeAsString(await store.exportJsonl(), flush: true);
    } else if (await ledger.exists()) {
      await ledger.copy(target.path);
    } else {
      await target.writeAsString('', flush: true);
    }
    await _pruneExports(exports);
    return target.path;
  }

  @override
  Future<void> eraseAll() async {
    if (await support.exists()) {
      await for (final entity in support.list()) {
        await entity.delete(recursive: true);
      }
    }
    await secure.deleteAll();
  }

  Future<void> _pruneExports(Directory directory) async {
    final files =
        await directory
            .list()
            .where((entity) => entity is File)
            .cast<File>()
            .where(
              (file) =>
                  file.uri.pathSegments.last.startsWith('ledger-export-') &&
                  file.path.endsWith('.jsonl'),
            )
            .toList()
          ..sort(
            (a, b) => a.statSync().modified.compareTo(b.statSync().modified),
          );
    while (files.length > 5) {
      await files.removeAt(0).delete();
    }
  }
}
