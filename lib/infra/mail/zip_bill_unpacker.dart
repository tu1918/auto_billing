import 'dart:convert';

import 'package:archive/archive.dart';

import '../../ports/bill_unpacker.dart';
import '../pdf/pdf_table_text.dart';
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
    // 单独选择的 XLSX 本身也是 ZIP 容器，必须先转成 CSV，不能交给 ZipDecoder。
    if (fileName != null && fileName.toLowerCase().endsWith('.xlsx')) {
      final csv = XlsxToCsv.tryConvert(bytes);
      if (csv == null) {
        throw const UnpackFailure(UnpackFailureKind.corrupt, 'XLSX 账单无法读取');
      }
      return [
        UnpackedBill(
          fileName: '${fileName.substring(0, fileName.length - 5)}.csv',
          bytes: utf8.encode(csv),
        ),
      ];
    }
    if (!_isZip(bytes)) {
      if (_looksLikePdf(bytes)) {
        return [_pdfBill(fileName ?? 'bill.pdf', bytes)];
      }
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
      final candidates = files
          .where(
            (entry) =>
                entry.name.toLowerCase().endsWith('.csv') ||
                _looksLikePdf(entry.content),
          )
          .toList();
      // 有些账单导出不给 .csv 扩展名；只有一个文件时直接当账单解析。
      final selected = candidates.isNotEmpty
          ? candidates
          : (files.length == 1 ? files : const <ArchiveFile>[]);

      if (selected.isEmpty) {
        final names = files.map((entry) => entry.name).take(5).join('、');
        throw UnpackFailure(
          UnpackFailureKind.corrupt,
          names.isEmpty ? '压缩包里没有文件' : '压缩包里没有找到 CSV/XLSX/PDF 文件（找到：$names）',
        );
      }

      final unpacked = <UnpackedBill>[];
      for (final entry in selected) {
        final content = entry.content;
        if (content.isEmpty) continue;
        final name = entry.name.split('/').last;
        if (_looksLikePdf(content)) {
          unpacked.add(_pdfBill(name, content));
          continue;
        }
        if (_looksLikeXlsx(name, content)) {
          final csv = XlsxToCsv.tryConvert(content);
          if (csv != null) {
            final base = name.toLowerCase().endsWith('.xlsx')
                ? name.substring(0, name.length - 5)
                : name;
            unpacked.add(
              UnpackedBill(fileName: '$base.csv', bytes: utf8.encode(csv)),
            );
            continue;
          }
        }
        unpacked.add(UnpackedBill(fileName: name, bytes: content));
      }
      if (unpacked.isEmpty) {
        throw const UnpackFailure(UnpackFailureKind.corrupt, '压缩包里的账单文件是空的');
      }
      return unpacked;
    } on ArchivePasswordException {
      if (password == null || password.isEmpty) {
        throw const UnpackFailure(
          UnpackFailureKind.passwordRequired,
          '这个账单压缩包需要解压密码',
        );
      }
      throw const UnpackFailure(UnpackFailureKind.wrongPassword, '解压密码不正确');
    } on ArchiveException catch (error) {
      throw UnpackFailure(
        UnpackFailureKind.corrupt,
        '压缩包损坏或格式不支持：${error.message}',
      );
    }
  }

  /// 抖音账单是 PDF：先把文字按表头还原成表格，再交给领域解析器。
  UnpackedBill _pdfBill(String name, List<int> bytes) {
    String text;
    try {
      text = extractPdfTableText(bytes);
    } catch (error) {
      throw UnpackFailure(UnpackFailureKind.corrupt, 'PDF 账单解析失败：$error');
    }
    if (text.trim().isEmpty) {
      throw const UnpackFailure(UnpackFailureKind.corrupt, 'PDF 里没有找到交易流水表格');
    }
    return UnpackedBill(fileName: name, bytes: utf8.encode(text));
  }

  bool _looksLikePdf(List<int> bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46;

  bool _looksLikeXlsx(String fileName, List<int> bytes) =>
      fileName.toLowerCase().endsWith('.xlsx') ||
      (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B);

  bool _isZip(List<int> bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
}
