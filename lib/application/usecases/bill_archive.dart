import '../../domain/model/bill_archive.dart';
import '../../ports/bill_archive_store.dart';

/// 解析成功后的账单留档：按账单 id 覆盖，最近的排在最前。
final class BillArchive {
  BillArchive({required this.store});

  final BillArchiveStore store;
  List<BillArchiveEntry> _entries = const [];

  List<BillArchiveEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    _entries = _sorted(await store.load());
  }

  /// 归档文件还没建立过：用于判断要不要做一次性旧数据回填。
  Future<bool> get isInitialized => store.exists();

  /// 回填结束（包括没有旧账单）后落一次盘，之后不再重复回填。
  Future<void> markInitialized() => store.save(_entries);

  Future<void> add(BillArchiveEntry entry) async {
    final next = [
      for (final item in _entries)
        if (item.id != entry.id) item,
      entry,
    ];
    await _save(_sorted(next));
  }

  /// 新识别到的码成功打开旧归档时，把码补进这条记录。
  Future<void> setPassword(String id, String password) async {
    final index = _entries.indexWhere((entry) => entry.id == id);
    if (index < 0 || _entries[index].password == password) return;
    final next = [..._entries];
    next[index] = next[index].copyWith(password: password);
    await _save(_sorted(next));
  }

  Future<void> remove(String id) async {
    if (_entries.every((item) => item.id != id)) return;
    await _save([
      for (final item in _entries)
        if (item.id != id) item,
    ]);
  }

  Future<void> clear() async {
    if (_entries.isEmpty) return;
    await _save(const []);
  }

  Future<void> _save(List<BillArchiveEntry> next) async {
    await store.save(next);
    _entries = List.unmodifiable(next);
  }

  List<BillArchiveEntry> _sorted(List<BillArchiveEntry> source) =>
      [...source]..sort((a, b) {
        final byTime = b.parsedAt.compareTo(a.parsedAt);
        return byTime != 0 ? byTime : a.fileName.compareTo(b.fileName);
      });
}
