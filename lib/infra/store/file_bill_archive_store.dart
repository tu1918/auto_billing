import 'dart:convert';
import 'dart:io';

import '../../domain/model/bill_archive.dart';
import '../../ports/bill_archive_store.dart';

/// 历史压缩包记录存在应用私有目录 `bill_archives.json`。坏文件按空归档处理：
/// 这只是解析结果的索引，丢了不影响账本。
final class FileBillArchiveStore implements BillArchiveStore {
  FileBillArchiveStore({required Directory directory})
    : _file = File(
        '${directory.path}${Platform.pathSeparator}bill_archives.json',
      );

  final File _file;

  @override
  Future<List<BillArchiveEntry>> load() async {
    try {
      if (!await _file.exists()) return const [];
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! List) return const [];
      return [for (final item in raw) ?BillArchiveEntry.tryFromJson(item)];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> save(List<BillArchiveEntry> entries) async {
    await _file.parent.create(recursive: true);
    await _file.writeAsString(
      jsonEncode([for (final entry in entries) entry.toJson()]),
    );
  }
}

/// 测试与降级场景用的内存实现，语义与文件实现一致。
final class MemoryBillArchiveStore implements BillArchiveStore {
  List<BillArchiveEntry> entries = const [];

  @override
  Future<List<BillArchiveEntry>> load() async => entries;

  @override
  Future<void> save(List<BillArchiveEntry> next) async => entries = next;
}
