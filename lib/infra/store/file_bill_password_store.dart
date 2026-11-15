import 'dart:convert';
import 'dart:io';

import '../../domain/model/bill_password.dart';
import '../../ports/bill_password_store.dart';

/// 密码本存在应用私有目录的 `bill_passwords.json`：
/// `{"passwords":[...],"bindings":{"alipay:账单.zip:1024":"123456"}}`。
/// 文件损坏时按空密码本处理——这些码都能重新读到，不值得让导入失败。
final class FileBillPasswordStore implements BillPasswordStore {
  FileBillPasswordStore({required Directory directory})
    : _file = File(
        '${directory.path}${Platform.pathSeparator}bill_passwords.json',
      );

  final File _file;

  @override
  Future<BillPasswordBook> load() async {
    try {
      if (!await _file.exists()) return BillPasswordBook.empty();
      return BillPasswordBook.fromJson(jsonDecode(await _file.readAsString()));
    } catch (_) {
      return BillPasswordBook.empty();
    }
  }

  @override
  Future<void> save(BillPasswordBook book) async {
    await _file.parent.create(recursive: true);
    await _file.writeAsString(jsonEncode(book.toJson()));
  }
}
