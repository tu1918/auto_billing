/// 从页面 / 通知的文本行里找解压码。
///
/// 只在出现「密码 / 解压码」这类关键词的地方取码：标签和值常被 OCR 拆成两行，
/// 所以关键词行本身、以及紧跟关键词行的下一行都算。码必须是 4–8 位、至少含一个
/// 数字，且左右不能再连着字母数字——这样订单号、金额、日期不会被切一段出来。
library;

const _keywords = ['解压密码', '解压码', '密码', '口令', '提取码'];

/// 前后都是边界：避免从 2026111520261115 里切出 8 位当密码。
final _token = RegExp(r'(?<![0-9A-Za-z])[A-Za-z0-9]{4,8}(?![0-9A-Za-z])');
final _digit = RegExp(r'\d');

bool _hasKeyword(String line) => _keywords.any(line.contains);

final _dateTime = RegExp(
  r'(\d{4})\s*[年/-]\s*(\d{1,2})\s*[月/-]\s*(\d{1,2})\s*日?\s*'
  r'(\d{1,2}):(\d{2})(?::(\d{2}))?',
);

/// 页面上的「申请时间」：OCR 可能把「申请」读错，所以只看带「时间」的行里的
/// 完整日期时间，取第一条（卡片列表里最新的那张在最上面）。
DateTime? extractRequestedAt(List<String> lines) {
  for (final raw in lines) {
    final line = raw.trim();
    if (!line.contains('时间')) continue;
    final match = _dateTime.firstMatch(line);
    if (match == null) continue;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = match.group(6) == null ? 0 : int.parse(match.group(6)!);
    if (month < 1 || month > 12) continue;
    if (day < 1 || day > 31) continue;
    if (hour > 23 || minute > 59 || second > 59) continue;
    return DateTime(year, month, day, hour, minute, second);
  }
  return null;
}

List<String> extractBillPasswords(List<String> lines) {
  final found = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    final previous = i == 0 ? '' : lines[i - 1].trim();
    final qualified = _hasKeyword(line) || _hasKeyword(previous);
    if (!qualified) continue;

    for (final match in _token.allMatches(line)) {
      final token = match.group(0)!;
      if (!_digit.hasMatch(token)) continue;
      if (!found.contains(token)) found.add(token);
    }
  }
  return found;
}
