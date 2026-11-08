import 'dart:convert';

import 'package:archive/archive.dart';

import '../../ports/bill_unpacker.dart';
import 'xlsx_to_csv.dart';

/// 微信/支付宝账单压缩包：CSV 直接取出，XLSX 转成 CSV 再交给解析器。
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
      final files = [
        for (final entry in archive.files)
          if (entry.isFile &&
              !entry.name.startsWith('__MACOSX/') &&
              !entry.name.split('/').last.startsWith('.'))
            entry,
      ];
      final csvs = files
          .where((entry) => entry.name.toLowerCase().endsWith('.csv'))
          .toList();
      // 有些账单导出不给 .csv 扩展名；只有一个文件时直接当账单解析。
      final selected = csvs.isNotEmpty
          ? csvs
          : (files.length == 1 ? files : const <ArchiveFile>[]);

      if (selected.isEmpty) {
        final names = files.map((entry) => entry.name).take(5).join('、');
        throw UnpackFailure(
          UnpackFailureKind.corrupt,
          names.isEmpty
              ? '压缩包里没有文件'
              : '压缩包里没有找到 CSV/XLSX 文件（找到：$names）',
        );
      }

      final bills = <UnpackedBill>[];
      for (final entry in selected) {
        final content = entry.content;
        if (content.isEmpty) continue;
        final name = entry.name.split('/').last;
        if (_looksLikeXlsx(name, content)) {
          final csv = XlsxToCsv.tryConvert(content);
          if (csv != null) {
            final base = name.toLowerCase().endsWith('.xlsx')
                ? name.substring(0, name.length - 5)
                : name;
            bills.add(
              UnpackedBill(fileName: '$base.csv', bytes: utf8.encode(csv)),
            );
            continue;
          }
        }
        bills.add(UnpackedBill(fileName: name, bytes: content));
      }
      if (bills.isEmpty) {
        throw const UnpackFailure(
          UnpackFailureKind.corrupt,
          '压缩包里的账单文件是空的',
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

  bool _looksLikeXlsx(String fileName, List<int> bytes) =>
      fileName.toLowerCase().endsWith('.xlsx') ||
      (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B);

  bool _isZip(List<int> bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
}
