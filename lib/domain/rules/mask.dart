import '../parser/csv_result.dart';

/// 连续 6 位以上的数字只留后 4 位。卡号、订单号都会命中的统一兜底。
String maskDigits(String text) => text.replaceAllMapped(
      RegExp(r'\d{6,}'),
      (match) {
        final value = match.group(0)!;
        return '${'*' * (value.length - 4)}${value.substring(value.length - 4)}';
      },
    );

/// 验证码一类的短数字整段打掉，不留后四位。
String maskSecrets(String text) => text.replaceAllMapped(
      RegExp(r'(验证码|动态码|校验码|密码)\s*[:：]?\s*(\d{4,8})'),
      (match) => '${match.group(1)}${'*' * match.group(2)!.length}',
    );

const _peerColumns = ['交易对方', '对方账号', '付款方', '收款方', '备注'];

String _maskCell(String cell) {
  if (cell.isEmpty) return cell;
  return '${cell.substring(0, 1)}${'*' * (cell.length - 1)}';
}

/// 诊断包里的原文行：先打掉验证码，再遮蔽参与方与备注列，最后兜底打掉长数字。
String maskCsvLine(String line, List<String> header) {
  var masked = maskSecrets(line);
  final fields = splitCsvLine(masked);
  if (header.isNotEmpty && header.length == fields.length) {
    for (var i = 0; i < fields.length; i++) {
      if (_peerColumns.contains(header[i])) {
        fields[i] = _maskCell(fields[i]);
      }
    }
    masked = fields.join(',');
  }
  return maskDigits(masked);
}
