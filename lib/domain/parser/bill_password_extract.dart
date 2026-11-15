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
