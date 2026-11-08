import '../parser/registry.dart';

/// 账单附件覆盖的日期区间。日期按自然日归属，不带时分秒。
final class BillPeriod {
  const BillPeriod(this.start, this.end);

  final DateTime start;
  final DateTime end;
}

/// 从附件名判断这是哪家的账单。只认账单文件，避免把邮件里的图片当成账单。
BillSource? billSourceOfAttachment(String fileName, {String? subject}) {
  final name = fileName.trim();
  final lower = name.toLowerCase();
  if (!lower.endsWith('.zip') && !lower.endsWith('.csv')) return null;

  if (name.contains('微信支付账单')) return BillSource.wechatCsv;
  if (name.contains('支付宝') &&
      (name.contains('交易明细') || name.contains('账单'))) {
    return BillSource.alipayCsv;
  }

  // 附件名被服务商改名时，用主题兜底；仍然只接受账单文件。
  final title = subject ?? '';
  if (title.contains('微信支付账单')) return BillSource.wechatCsv;
  if (title.contains('支付宝') &&
      (title.contains('交易明细') || title.contains('账单'))) {
    return BillSource.alipayCsv;
  }
  return null;
}

/// 微信/支付宝的附件名通常带 `(20261001-20261031)`；取不到就返回 null。
BillPeriod? billPeriodOfFileName(String fileName) {
  final match = RegExp(
    r'\((\d{4})-?(\d{2})-?(\d{2})[-_至](\d{4})-?(\d{2})-?(\d{2})\)',
  ).firstMatch(fileName);
  if (match == null) return null;

  int part(int index) => int.parse(match.group(index)!);
  final start = _date(part(1), part(2), part(3));
  final end = _date(part(4), part(5), part(6));
  if (start == null || end == null || start.isAfter(end)) return null;
  return BillPeriod(start, end);
}

DateTime? _date(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final value = DateTime(year, month, day);
  if (value.year != year || value.month != month || value.day != day) {
    return null;
  }
  return value;
}
