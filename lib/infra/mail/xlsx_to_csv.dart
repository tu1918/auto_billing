import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// 微信导出的账单是 XLSX：表头前有说明行，交易时间是 Excel 序列号。
/// 这里把它转成 CSV 文本，交给现有的微信解析器。
final class XlsxToCsv {
  const XlsxToCsv._();

  static String? tryConvert(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final files = <String, List<int>>{
        for (final file in archive.files)
          if (file.isFile) file.name: file.content,
      };

      final shared = _readSharedStrings(files['xl/sharedStrings.xml']);
      final styles = _readStyles(files['xl/styles.xml']);
      final sheetName = _firstSheetName(files.keys);
      if (sheetName == null) return null;
      final sheet = files[sheetName];
      if (sheet == null) return null;
      return _convertSheet(sheet, shared, styles);
    } catch (_) {
      return null;
    }
  }

  static String? _firstSheetName(Iterable<String> names) {
    for (final name in names) {
      if (name.startsWith('xl/worksheets/sheet') && name.endsWith('.xml')) {
        return name;
      }
    }
    return null;
  }

  static List<String> _readSharedStrings(List<int>? bytes) {
    if (bytes == null) return const [];
    final document = XmlDocument.parse(utf8.decode(bytes));
    return [
      for (final item in document.findAllElements('si'))
        item.findAllElements('t').map((node) => node.innerText).join(),
    ];
  }

  static _XlsxStyles _readStyles(List<int>? bytes) {
    if (bytes == null) return const _XlsxStyles({});
    final document = XmlDocument.parse(utf8.decode(bytes));

    final customFormats = <int, String>{};
    for (final format in document.findAllElements('numFmt')) {
      final id = int.tryParse(format.getAttribute('numFmtId') ?? '');
      if (id == null) continue;
      customFormats[id] = format.getAttribute('formatCode') ?? '';
    }

    final dateStyles = <int>{};
    final cellXfs = document.findAllElements('cellXfs').toList();
    if (cellXfs.isNotEmpty) {
      var index = 0;
      for (final xf in cellXfs.first.findElements('xf')) {
        final id = int.tryParse(xf.getAttribute('numFmtId') ?? '0') ?? 0;
        if (_isDateFormat(id, customFormats[id])) dateStyles.add(index);
        index++;
      }
    }
    return _XlsxStyles(dateStyles);
  }

  static bool _isDateFormat(int id, String? code) {
    if ((id >= 14 && id <= 22) ||
        (id >= 45 && id <= 47) ||
        (id >= 50 && id <= 58)) {
      return true;
    }
    if (code == null) return false;
    final lower = code.toLowerCase();
    return lower.contains('yy') ||
        lower.contains('dd') ||
        lower.contains('hh') ||
        lower.contains('ss') ||
        lower.contains('年') ||
        lower.contains('月') ||
        lower.contains('日');
  }

  static String _convertSheet(
    List<int> bytes,
    List<String> shared,
    _XlsxStyles styles,
  ) {
    final document = XmlDocument.parse(utf8.decode(bytes));
    final buffer = StringBuffer();

    for (final row in document.findAllElements('row')) {
      final cells = <int, String>{};
      for (final cell in row.findElements('c')) {
        final index = _columnIndex(cell.getAttribute('r') ?? '');
        if (index < 0) continue;
        final value = _cellValue(cell, shared, styles);
        if (value != null) cells[index] = value;
      }
      if (cells.isEmpty) {
        buffer.writeln();
        continue;
      }
      final maxIndex = cells.keys.reduce((a, b) => a > b ? a : b);
      final fields = [
        for (var i = 0; i <= maxIndex; i++) cells[i] ?? '',
      ];
      buffer.writeln(fields.map(_escapeCsv).join(','));
    }
    return buffer.toString();
  }

  static String? _cellValue(
    XmlElement cell,
    List<String> shared,
    _XlsxStyles styles,
  ) {
    final type = cell.getAttribute('t');
    final styleIndex = int.tryParse(cell.getAttribute('s') ?? '');
    final values = cell.findElements('v').toList();
    final raw = values.isEmpty ? null : values.first.innerText;

    if (type == 's' && raw != null) {
      final index = int.tryParse(raw);
      if (index == null || index < 0 || index >= shared.length) return '';
      return shared[index];
    }
    if (type == 'inlineStr') {
      return cell.findAllElements('t').map((node) => node.innerText).join();
    }
    if (type == 'str' || type == 'b') return raw ?? '';
    if (raw == null) return null;

    final serial = double.tryParse(raw);
    if (serial != null &&
        styleIndex != null &&
        styles.dateStyles.contains(styleIndex)) {
      return _formatExcelDate(serial);
    }
    return raw;
  }

  static int _columnIndex(String reference) {
    final match = RegExp(r'^([A-Z]+)').firstMatch(reference.toUpperCase());
    if (match == null) return -1;
    var value = 0;
    for (final code in match.group(1)!.codeUnits) {
      value = value * 26 + (code - 64);
    }
    return value - 1;
  }

  static String _formatExcelDate(double serial) {
    final epoch = DateTime(1899, 12, 30);
    final date = epoch.add(
      Duration(milliseconds: (serial * 86400000).round()),
    );
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }

  static String _escapeCsv(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}

final class _XlsxStyles {
  const _XlsxStyles(this.dateStyles);

  final Set<int> dateStyles;
}
