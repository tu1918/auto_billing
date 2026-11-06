import '../model/draft.dart';

final class CsvParseResult {
  const CsvParseResult({
    this.drafts = const [],
    this.issues = const [],
    this.headerColumns = const [],
    this.balanceCents,
  });

  final List<TxnDraft> drafts;
  final List<ParseIssue> issues;
  final List<String> headerColumns;

  /// 只有银行短信带余额。
  final int? balanceCents;
}

final class ParseFormatException implements Exception {
  const ParseFormatException(this.message, this.missingColumns);

  final String message;
  final List<String> missingColumns;

  @override
  String toString() => 'ParseFormatException: $message（缺失列：${missingColumns.join('、')}）';
}

/// 账单 CSV 的字段可能含逗号，按双引号规则切分。
List<String> splitCsvLine(String line) {
  final fields = <String>[];
  final buffer = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (char == '"') {
      if (quoted && i + 1 < line.length && line[i + 1] == '"') {
        buffer.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (char == ',' && !quoted) {
      fields.add(buffer.toString().trim());
      buffer.clear();
    } else {
      buffer.write(char);
    }
  }
  fields.add(buffer.toString().trim());
  return fields;
}
