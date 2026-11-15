import '../domain/model/bill_password.dart';

/// 解压码密码本的持久化端口。坏数据由实现方吞掉，读成空密码本。
abstract interface class BillPasswordStore {
  Future<BillPasswordBook> load();

  Future<void> save(BillPasswordBook book);
}
