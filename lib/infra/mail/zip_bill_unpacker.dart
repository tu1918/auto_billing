import 'package:archive/archive.dart';

import '../../ports/bill_unpacker.dart';

/// 微信/支付宝账单压缩包只包含 CSV，取出来交给解析器。
final class ZipBillUnpacker implements BillUnpacker {
  const ZipBillUnpacker();

  @override
  Future<List<UnpackedBill>> unpack(
    List<int> bytes, {
    String? fileName,
    String? password,
  }) async {
    if (!_isZip(bytes)) {
      return [UnpackedBill(fileName: fileName ?? 'bill.csv', bytes: bytes)];
    }

    try {
      final archive = ZipDecoder().decodeBytes(bytes, password: password);
      final bills = <UnpackedBill>[];
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        if (!entry.name.toLowerCase().endsWith('.csv')) continue;
        final content = entry.content;
        if (content.isEmpty) continue;
        bills.add(
          UnpackedBill(
            fileName: entry.name.split('/').last,
            bytes: content,
          ),
        );
      }
      if (bills.isEmpty) {
        throw const UnpackFailure(
          UnpackFailureKind.corrupt,
          '压缩包里没有找到 CSV 文件',
        );
      }
      return bills;
    } on ArchivePasswordException {
      if (password == null || password.isEmpty) {
        throw const UnpackFailure(
          UnpackFailureKind.passwordRequired,
          '这个账单压缩包需要解压密码',
        );
      }
      throw const UnpackFailure(
        UnpackFailureKind.wrongPassword,
        '解压密码不正确',
      );
    } on ArchiveException catch (error) {
      throw UnpackFailure(
        UnpackFailureKind.corrupt,
        '压缩包损坏或格式不支持：${error.message}',
      );
    }
  }

  bool _isZip(List<int> bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
}
