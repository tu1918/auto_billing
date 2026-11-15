import '../domain/model/bill_archive.dart';

/// 账单归档的持久化端口。坏数据由实现方吞掉，读成空归档。
abstract interface class BillArchiveStore {
  Future<List<BillArchiveEntry>> load();

  Future<void> save(List<BillArchiveEntry> entries);
}
