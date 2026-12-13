import '../parser/registry.dart';

/// 抖音账单暂时停用（2026-11-15）：账单里的「抖音月付」「抖音零钱&银行卡」
/// 混合支付、退款回流与支付页面采集对不上账，先把导入入口关掉。
/// 解析器、收件箱与测试都保留，改回 `true` 即可恢复（IMAP 搜索条件同步开关）。
const douyinBillImportEnabled = false;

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
  if (!lower.endsWith('.zip') &&
      !lower.endsWith('.csv') &&
      !lower.endsWith('.xlsx') &&
      !lower.endsWith('.pdf')) {
    return null;
  }

  final title = subject ?? '';
  final titleLower = title.toLowerCase();
  final titleHasAlipay = title.contains('支付宝') || titleLower.contains('alipay');
  final titleHasWechat = title.contains('微信') || titleLower.contains('wechat');

  // 抖音支付导出的压缩包名以 dy_ 开头，里面是 PDF 流水。
  if (douyinBillImportEnabled &&
      (name.contains('抖音') ||
          lower.startsWith('dy_') ||
          lower.contains('douyin'))) {
    return BillSource.douyinPdf;
  }

  // 京东交易流水 / 美团账单也是账单附件，各自使用独立的解析器。
  if (name.contains('京东') &&
      (name.contains('交易流水') || name.contains('账单') || name.contains('明细'))) {
    return BillSource.jdCsv;
  }
  if ((name.contains('美团') &&
          (name.contains('账单') ||
              name.contains('交易') ||
              name.contains('明细'))) ||
      lower.contains('meituan')) {
    return BillSource.meituanCsv;
  }

  // 小荷包导出的是自己的「余额收支明细」，文件名同样带「支付宝」，
  // 必须排在支付宝主账单之前识别。
  if (name.contains('小荷包') && name.contains('明细')) {
    return BillSource.pouchCsv;
  }

  // 英文导出名：alipay_record_... / wechat_bill_...
  if (lower.contains('alipay')) return BillSource.alipayCsv;
  if (lower.contains('wechat')) return BillSource.wechatCsv;
  if (lower.contains('jd_bill') || lower.contains('jingdong')) {
    return BillSource.jdCsv;
  }

  if (name.contains('支付宝') &&
      (name.contains('账单') ||
          name.contains('交易明细') ||
          lower.contains('record') ||
          lower.contains('bill'))) {
    return BillSource.alipayCsv;
  }
  if (name.contains('微信') &&
      (name.contains('账单') ||
          name.contains('支付') ||
          lower.contains('bill') ||
          lower.contains('pay'))) {
    return BillSource.wechatCsv;
  }

  // 附件名被服务商改成 download.zip / record.csv 时，用主题兜底。
  if (title.contains('小荷包') && title.contains('明细')) {
    return BillSource.pouchCsv;
  }
  if (titleHasAlipay && (title.contains('账单') || title.contains('交易明细'))) {
    return BillSource.alipayCsv;
  }
  if (titleHasWechat && (title.contains('账单') || title.contains('支付'))) {
    return BillSource.wechatCsv;
  }
  if (title.contains('京东') &&
      (title.contains('交易流水') ||
          title.contains('账单') ||
          title.contains('明细'))) {
    return BillSource.jdCsv;
  }
  if (title.contains('美团') &&
      (title.contains('账单') || title.contains('交易') || title.contains('明细'))) {
    return BillSource.meituanCsv;
  }
  if (douyinBillImportEnabled &&
      title.contains('抖音') &&
      (title.contains('账单') || title.contains('交易') || title.contains('流水'))) {
    return BillSource.douyinPdf;
  }
  return null;
}

/// 邮件是否值得抓下来细看：主题像账单，或来自已知的账单发件人。
///
/// 抖音的账单邮件不一定在主题里写「账单」「流水」，只按主题过滤会整封漏掉，
/// 所以发件人地址也算一条线索。抖音账单停用期间这条线索一起关掉。
bool looksLikeBillMail({String? subject, String? from}) {
  final title = subject ?? '';
  final titleLower = title.toLowerCase();
  if (title.contains('微信') ||
      title.contains('支付宝') ||
      title.contains('小荷包') ||
      title.contains('京东') ||
      title.contains('美团') ||
      title.contains('账单') ||
      title.contains('交易明细') ||
      title.contains('流水') ||
      titleLower.contains('alipay') ||
      titleLower.contains('wechat') ||
      titleLower.contains('bill') ||
      (douyinBillImportEnabled &&
          (title.contains('抖音') || titleLower.contains('douyin')))) {
    return true;
  }

  final sender = (from ?? '').toLowerCase();
  return sender.contains('wechatpay') ||
      sender.contains('wechat') ||
      sender.contains('alipay') ||
      (douyinBillImportEnabled && sender.contains('douyin'));
}

/// 微信/支付宝的附件名通常带 `(20261001-20261031)`；
/// 英文导出名可能是 `alipay_record_20261001_20261031.zip`，也一并支持。
BillPeriod? billPeriodOfFileName(String fileName) {
  final parenthesized = RegExp(
    r'\((\d{4})-?(\d{2})-?(\d{2})[-_至](\d{4})-?(\d{2})-?(\d{2})\)',
  ).firstMatch(fileName);
  if (parenthesized != null) {
    return _periodOf(parenthesized, 1, 2, 3, 4, 5, 6);
  }

  final compact = RegExp(r'(\d{4})(\d{2})(\d{2})[-_](\d{4})(\d{2})(\d{2})')
      .firstMatch(fileName);
  if (compact != null) {
    return _periodOf(compact, 1, 2, 3, 4, 5, 6);
  }
  return null;
}

BillPeriod? _periodOf(
  RegExpMatch match,
  int y1,
  int m1,
  int d1,
  int y2,
  int m2,
  int d2,
) {
  int part(int index) => int.parse(match.group(index)!);
  final start = _date(part(y1), part(m1), part(d1));
  final end = _date(part(y2), part(m2), part(d2));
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
