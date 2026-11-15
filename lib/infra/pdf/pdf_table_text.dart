import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 把 PDF 里的表格文字按表头列对齐成制表符分隔的行。
///
/// 只做版式还原：按 y 分行、按与表头各列中心的距离归列，换行拆开的单元格
/// 留在原列，由领域解析器并回上一条记录。没有表头的页面（签名页、说明页）
/// 不产出任何行。
String extractPdfTableText(List<int> bytes) {
  final document = _PdfDocument(bytes);
  final lines = <String>[];

  for (final page in document.pages()) {
    final runs = document.textRuns(page);
    if (runs.isEmpty) continue;

    final rows = _groupRows(runs);
    final headerAt = rows.indexWhere(_isTableHeader);
    if (headerAt < 0) continue;

    final anchors = [for (final run in rows[headerAt]) run.x]..sort();

    for (var i = headerAt; i < rows.length; i++) {
      lines.add(_rowText(rows[i], anchors));
    }
  }

  return lines.join('\n');
}

bool _isTableHeader(List<_TextRun> row) {
  final texts = row.map((run) => run.text).toList();
  return texts.any((text) => text.contains('交易时间')) &&
      texts.any((text) => text.contains('收/支'));
}

List<List<_TextRun>> _groupRows(List<_TextRun> runs) {
  final sorted = [...runs]
    ..sort((a, b) => a.y == b.y ? a.x.compareTo(b.x) : b.y.compareTo(a.y));
  final rows = <List<_TextRun>>[];
  for (final run in sorted) {
    if (rows.isNotEmpty && (rows.last.first.y - run.y).abs() <= 1.0) {
      rows.last.add(run);
    } else {
      rows.add([run]);
    }
  }
  return rows;
}

String _rowText(List<_TextRun> row, List<double> anchors) {
  final cells = List<String>.filled(anchors.length, '');
  for (final run in row) {
    var best = 0;
    for (var i = 1; i < anchors.length; i++) {
      if ((anchors[i] - run.x).abs() < (anchors[best] - run.x).abs()) best = i;
    }
    cells[best] += run.text;
  }
  return cells.map((cell) => cell.trim()).join('\t');
}

final class _TextRun {
  const _TextRun(this.x, this.y, this.text);

  final double x;
  final double y;
  final String text;
}

final class _PdfDocument {
  _PdfDocument(List<int> bytes)
    : _latin1 = latin1.decode(Uint8List.fromList(bytes)) {
    _scanObjects();
  }

  final String _latin1;
  final Map<int, _Object> _objects = {};

  void _scanObjects() {
    for (final match in RegExp(r'(\d+)\s+\d+\s+obj\b').allMatches(_latin1)) {
      final end = _latin1.indexOf('endobj', match.end);
      if (end < 0) continue;
      final number = int.parse(match.group(1)!);
      // 增量更新里同一个对象号可以出现多次，最后一次生效。
      _objects[number] = _Object(match.end, end);
    }
  }

  String _body(int number) {
    final object = _objects[number];
    if (object == null) return '';
    return _latin1.substring(object.start, object.end);
  }

  List<int> pages() {
    final catalog = _objects.keys.firstWhere(
      (number) => RegExp(r'/Type\s*/Catalog\b').hasMatch(_body(number)),
      orElse: () => -1,
    );
    final ordered = <int>[];
    if (catalog >= 0) {
      final root = _refAfter(_body(catalog), '/Pages');
      if (root != null) _collectPages(root, ordered, <int>{});
    }
    if (ordered.isEmpty) {
      for (final number in _objects.keys) {
        if (RegExp(r'/Type\s*/Page\b').hasMatch(_body(number))) {
          ordered.add(number);
        }
      }
    }
    return ordered;
  }

  void _collectPages(int number, List<int> out, Set<int> seen) {
    if (!seen.add(number)) return;
    final body = _body(number);
    if (RegExp(r'/Type\s*/Pages\b').hasMatch(body)) {
      for (final child in _refsInArray(body, '/Kids')) {
        _collectPages(child, out, seen);
      }
      return;
    }
    if (RegExp(r'/Type\s*/Page\b').hasMatch(body)) out.add(number);
  }

  Uint8List pageContent(int page) {
    final value = _valueAfter(_body(page), '/Contents');
    final numbers = <int>[];
    if (value != null && value.startsWith('[')) {
      numbers.addAll(_refsInArray(_body(page), '/Contents'));
    } else {
      final ref = _refAfter(_body(page), '/Contents');
      if (ref != null) numbers.add(ref);
    }
    final buffer = BytesBuilder();
    for (final number in numbers) {
      final data = _decodedStream(number);
      if (data != null) {
        buffer.add(data);
        buffer.addByte(10);
      }
    }
    return buffer.takeBytes();
  }

  Map<String, bool> fontEncodings(int page) {
    final fonts = <String, bool>{};
    var resources = _dictValue(_body(page), '/Resources');
    if (resources == null) {
      final ref = _refAfter(_body(page), '/Resources');
      if (ref != null) resources = _body(ref);
    }
    if (resources == null) return fonts;

    var fontDict = _dictValue(resources, '/Font');
    if (fontDict == null) {
      final ref = _refAfter(resources, '/Font');
      if (ref != null) fontDict = _body(ref);
    }
    if (fontDict == null) return fonts;

    for (final match in RegExp(
      r'/([^\s/<>\[\]()]+)\s+(\d+)\s+\d+\s+R',
    ).allMatches(fontDict)) {
      final font = _body(int.parse(match.group(2)!));
      fonts[match.group(1)!] =
          RegExp(r'/Subtype\s*/Type0\b').hasMatch(font) ||
          RegExp(r'/Encoding\s*/Identity-H\b').hasMatch(font);
    }
    return fonts;
  }

  List<_TextRun> textRuns(int page) {
    final fonts = fontEncodings(page);
    return _ContentReader(pageContent(page), fonts).read();
  }

  Uint8List? _decodedStream(int number) {
    final body = _body(number);
    final streamAt = body.indexOf('stream');
    if (streamAt < 0) return null;
    var start = streamAt + 6;
    if (start < body.length && body.codeUnitAt(start) == 13) start++;
    if (start < body.length && body.codeUnitAt(start) == 10) start++;
    final end = body.lastIndexOf('endstream');
    if (end <= start) return null;

    final data = latin1.encode(body.substring(start, end));
    if (!body.substring(0, streamAt).contains('/FlateDecode')) {
      return Uint8List.fromList(data);
    }
    try {
      return const ZLibDecoder().decodeBytes(data);
    } on Object {
      try {
        return const ZLibDecoder().decodeBytes(data, raw: true);
      } on Object {
        return null;
      }
    }
  }
}

final class _Object {
  const _Object(this.start, this.end);

  final int start;
  final int end;
}

String? _valueAfter(String body, String key) {
  final at = body.indexOf(key);
  if (at < 0) return null;
  var i = at + key.length;
  while (i < body.length && _isSpace(body.codeUnitAt(i))) {
    i++;
  }
  if (i >= body.length) return null;
  if (body.startsWith('<<', i)) {
    var depth = 0;
    var j = i;
    while (j < body.length - 1) {
      if (body.startsWith('<<', j)) {
        depth++;
        j += 2;
      } else if (body.startsWith('>>', j)) {
        depth--;
        j += 2;
        if (depth == 0) return body.substring(i, j);
      } else {
        j++;
      }
    }
    return null;
  }
  return body.substring(i);
}

String? _dictValue(String body, String key) {
  final value = _valueAfter(body, key);
  if (value == null || !value.startsWith('<<')) return null;
  var depth = 0;
  for (var i = 0; i < value.length - 1; i++) {
    if (value.startsWith('<<', i)) {
      depth++;
      i++;
    } else if (value.startsWith('>>', i)) {
      depth--;
      i++;
      if (depth == 0) return value.substring(0, i + 1);
    }
  }
  return null;
}

int? _refAfter(String body, String key) {
  final at = body.indexOf(key);
  if (at < 0) return null;
  final match = RegExp(r'(\d+)\s+\d+\s+R')
      .firstMatch(body.substring(at + key.length));
  return match == null ? null : int.parse(match.group(1)!);
}

List<int> _refsInArray(String body, String key) {
  final value = _valueAfter(body, key);
  if (value == null || !value.startsWith('[')) return const [];
  return [
    for (final match in RegExp(r'(\d+)\s+\d+\s+R').allMatches(value))
      int.parse(match.group(1)!),
  ];
}

bool _isSpace(int byte) =>
    byte == 0x00 ||
    byte == 0x09 ||
    byte == 0x0A ||
    byte == 0x0C ||
    byte == 0x0D ||
    byte == 0x20;

bool _isDelimiter(int byte) =>
    byte == 0x28 ||
    byte == 0x29 ||
    byte == 0x3C ||
    byte == 0x3E ||
    byte == 0x5B ||
    byte == 0x5D ||
    byte == 0x7B ||
    byte == 0x7D ||
    byte == 0x2F ||
    byte == 0x25;

/// 只认文本定位与显示操作符：BT/ET、Tf、Td/TD/Tm/T*、Tj/TJ/'/"。
final class _ContentReader {
  _ContentReader(this._bytes, this._fonts);

  final Uint8List _bytes;
  final Map<String, bool> _fonts;

  var _index = 0;
  var _x = 0.0;
  var _y = 0.0;
  var _leading = 0.0;
  var _twoByte = false;
  final _runs = <_TextRun>[];
  final _operands = <Object>[];
  final _arrays = <List<Object>>[];

  List<_TextRun> read() {
    while (_index < _bytes.length) {
      final token = _nextToken();
      if (token == null) continue;
      if (token is String && _isOperator(token)) {
        _operator(token);
      } else if (_arrays.isNotEmpty) {
        _arrays.last.add(token);
      } else {
        _operands.add(token);
      }
    }
    return _runs;
  }

  bool _isOperator(String token) => const {
    'BT',
    'ET',
    'Tf',
    'Td',
    'TD',
    'Tm',
    'T*',
    'TL',
    'Tj',
    'TJ',
    "'",
    '"',
  }.contains(token);

  void _operator(String token) {
    switch (token) {
      case 'BT':
        _x = 0;
        _y = 0;
      case 'Tf':
        if (_operands.length >= 2) {
          final name = (_operands[_operands.length - 2] as String).substring(1);
          _twoByte = _fonts[name] ?? false;
        }
      case 'Td':
        if (_operands.length >= 2) {
          _x += _number(_operands[_operands.length - 2]);
          _y += _number(_operands.last);
        }
      case 'TD':
        if (_operands.length >= 2) {
          _x += _number(_operands[_operands.length - 2]);
          _y += _number(_operands.last);
          _leading = -_number(_operands.last);
        }
      case 'Tm':
        if (_operands.length >= 6) {
          _x = _number(_operands[_operands.length - 2]);
          _y = _number(_operands.last);
        }
      case 'T*':
        _y -= _leading;
      case 'TL':
        if (_operands.isNotEmpty) _leading = _number(_operands.last);
      case 'Tj':
        if (_operands.isNotEmpty && _operands.last is Uint8List) {
          _show(_operands.last as Uint8List);
        }
      case 'TJ':
        if (_operands.isNotEmpty && _operands.last is List) {
          final buffer = BytesBuilder();
          for (final part in _operands.last as List) {
            if (part is Uint8List) buffer.add(part);
          }
          _show(buffer.takeBytes());
        }
      case "'":
        _y -= _leading;
        if (_operands.isNotEmpty && _operands.last is Uint8List) {
          _show(_operands.last as Uint8List);
        }
      case '"':
        _y -= _leading;
        if (_operands.isNotEmpty && _operands.last is Uint8List) {
          _show(_operands.last as Uint8List);
        }
    }
    _operands.clear();
    _arrays.clear();
  }

  void _show(Uint8List data) {
    final text = _decode(data);
    if (text.isEmpty) return;
    _runs.add(_TextRun(_x, _y, text));
  }

  String _decode(Uint8List data) {
    if (!_twoByte) return String.fromCharCodes(data);
    final units = <int>[];
    for (var i = 0; i + 1 < data.length; i += 2) {
      units.add((data[i] << 8) | data[i + 1]);
    }
    return String.fromCharCodes(units);
  }

  double _number(Object value) => value is double ? value : 0;

  Object? _nextToken() {
    _skipSpace();
    if (_index >= _bytes.length) return null;

    final byte = _bytes[_index];
    switch (byte) {
      case 0x28: // (
        return _literal();
      case 0x3C: // <
        if (_index + 1 < _bytes.length && _bytes[_index + 1] == 0x3C) {
          _index += 2;
          return '<<';
        }
        return _hexString();
      case 0x3E: // >
        if (_index + 1 < _bytes.length && _bytes[_index + 1] == 0x3E) {
          _index += 2;
          return '>>';
        }
        _index++;
        return null;
      case 0x5B: // [
        _index++;
        final array = <Object>[];
        _arrays.add(array);
        return null;
      case 0x5D: // ]
        _index++;
        if (_arrays.isNotEmpty) {
          final array = _arrays.removeLast();
          if (_arrays.isNotEmpty) {
            _arrays.last.add(array);
          } else {
            _operands.add(array);
          }
        }
        return null;
      case 0x2F: // /
        return _name();
    }

    if (byte == 0x2B ||
        byte == 0x2D ||
        byte == 0x2E ||
        (byte >= 0x30 && byte <= 0x39)) {
      return _numberToken();
    }
    final token = _operatorToken();
    if (token.isEmpty) {
      // 孤立的定界符：跳过，避免原地打转。
      _index++;
      return null;
    }
    return token;
  }

  void _skipSpace() {
    while (_index < _bytes.length) {
      final byte = _bytes[_index];
      if (_isSpace(byte)) {
        _index++;
      } else if (byte == 0x25) {
        while (_index < _bytes.length &&
            _bytes[_index] != 0x0A &&
            _bytes[_index] != 0x0D) {
          _index++;
        }
      } else {
        break;
      }
    }
  }

  Uint8List _literal() {
    _index++;
    final out = <int>[];
    var depth = 1;
    while (_index < _bytes.length) {
      final byte = _bytes[_index++];
      if (byte == 0x5C) {
        if (_index >= _bytes.length) break;
        final escaped = _bytes[_index++];
        switch (escaped) {
          case 0x6E:
            out.add(0x0A);
          case 0x72:
            out.add(0x0D);
          case 0x74:
            out.add(0x09);
          case 0x62:
            out.add(0x08);
          case 0x66:
            out.add(0x0C);
          case 0x28:
            out.add(0x28);
          case 0x29:
            out.add(0x29);
          case 0x5C:
            out.add(0x5C);
          case 0x0A:
            break;
          case 0x0D:
            if (_index < _bytes.length && _bytes[_index] == 0x0A) _index++;
          default:
            if (escaped >= 0x30 && escaped <= 0x37) {
              var value = escaped - 0x30;
              var count = 1;
              while (count < 3 &&
                  _index < _bytes.length &&
                  _bytes[_index] >= 0x30 &&
                  _bytes[_index] <= 0x37) {
                value = value * 8 + (_bytes[_index] - 0x30);
                _index++;
                count++;
              }
              out.add(value & 0xFF);
            } else {
              out.add(escaped);
            }
        }
      } else if (byte == 0x28) {
        depth++;
        out.add(byte);
      } else if (byte == 0x29) {
        depth--;
        if (depth == 0) break;
        out.add(byte);
      } else {
        out.add(byte);
      }
    }
    return Uint8List.fromList(out);
  }

  Uint8List _hexString() {
    _index++;
    final digits = StringBuffer();
    while (_index < _bytes.length && _bytes[_index] != 0x3E) {
      final byte = _bytes[_index++];
      if (!_isSpace(byte)) digits.writeCharCode(byte);
    }
    if (_index < _bytes.length) _index++;
    var hex = digits.toString();
    if (hex.length.isOdd) hex = '${hex}0';
    return Uint8List.fromList([
      for (var i = 0; i + 1 < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  String _name() {
    _index++;
    final start = _index;
    while (_index < _bytes.length &&
        !_isSpace(_bytes[_index]) &&
        !_isDelimiter(_bytes[_index])) {
      _index++;
    }
    return '/${_latin1Slice(start, _index)}';
  }

  double _numberToken() {
    final start = _index;
    while (_index < _bytes.length) {
      final byte = _bytes[_index];
      if ((byte >= 0x30 && byte <= 0x39) ||
          byte == 0x2B ||
          byte == 0x2D ||
          byte == 0x2E) {
        _index++;
      } else {
        break;
      }
    }
    return double.tryParse(_latin1Slice(start, _index)) ?? 0;
  }

  String _operatorToken() {
    final start = _index;
    while (_index < _bytes.length &&
        !_isSpace(_bytes[_index]) &&
        !_isDelimiter(_bytes[_index])) {
      _index++;
    }
    return _latin1Slice(start, _index);
  }

  String _latin1Slice(int start, int end) =>
      String.fromCharCodes(_bytes.sublist(start, end));
}
