import '../../core/money.dart';
import '../model/draft.dart';
import '../model/page_text.dart';
import 'csv_result.dart';

const paymentPageParserVersion = 1;

const _wechatPackage = 'com.tencent.mm';
const _alipayPackage = 'com.eg.android.AlipayGphone';

const _successWords = [
  '支付成功',
  '付款成功',
  '交易成功',
  '转账成功',
  '对方已收款',
  '已被接收',
  '收款到账',
  '收款成功',
];

/// 支付页、密码页、历史账单页都会出现金额，只有结果页才允许记账。
const _rejectWords = [
  '请输入支付密码',
  '确认支付',
  '确认付款',
  '支付失败',
  '交易关闭',
  '已退还',
  '退款中',
  '待支付',
  '全部账单',
];

/// 「账单详情」「交易详情」是结果页上的入口链接，不能当拒绝词。
/// 历史/详情页改按 Activity 识别。
final _historyActivity = RegExp(
  r'detail|orderinfo|billhistory|transactionrecord',
  caseSensitive: false,
);

const _amountLabels = [
  '实付款',
  '实付金额',
  '实际支付',
  '支付金额',
  '付款金额',
  '转账金额',
  '收款金额',
];

const _marketingWords = ['优惠', '红包', '立减', '积分', '返现', '优惠券', '抵扣'];

const _counterpartyLabels = ['商户全称', '商户名称', '收款方', '付款方', '交易对方'];

const _timeLabels = ['支付时间', '付款时间', '交易时间', '转账时间'];

const _orderIdLabels = ['交易单号', '订单号', '商户单号'];

const _inflowWords = ['收款到账', '收款成功'];

/// 带货币符号或「元」的金额。日期、单号里的数字因此不会被当成金额。
final _currencyAmount = RegExp(
  r'(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)|([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*元',
);

/// 标签后面直接跟数字时没有货币标记，按紧邻的数值读。
final _bareAmount = RegExp(r'([0-9][0-9,]*(?:\.[0-9]{1,2})?)');

final _dateTime = RegExp(
  r'(\d{4})\s*[-/年]\s*(\d{1,2})\s*[-/月]\s*(\d{1,2})\s*日?'
  r'(?:\s*(\d{1,2}):(\d{2})(?::(\d{2}))?)?',
);

final _orderIdValue = RegExp(r'[A-Za-z0-9][A-Za-z0-9_-]*');

final _separator = RegExp(r'^[\s:：·•]+');

CsvParseResult _issue(String field, String message) => CsvParseResult(
  issues: [ParseIssue(rowIndex: 0, field: field, message: message)],
);

String? _textAfter(String line, String label) {
  final at = line.indexOf(label);
  if (at < 0) return null;
  final rest = line
      .substring(at + label.length)
      .replaceFirst(_separator, '')
      .trim();
  return rest.isEmpty ? null : rest;
}

List<String> _amountTextsIn(String text) => [
  for (final match in _currencyAmount.allMatches(text))
    match.group(1) ?? match.group(2)!,
];

String? _firstBareAmount(String text) {
  final match = _bareAmount.firstMatch(text);
  return match?.group(1);
}

/// 页面成功词与拒绝词都按整页判断：命中拒绝词先否决，再说成功。
String? _rejectWordOf(List<String> lines) {
  for (final line in lines) {
    for (final word in _rejectWords) {
      if (line.contains(word)) return word;
    }
  }
  return null;
}

bool _hasSuccessWord(List<String> lines) =>
    lines.any((line) => _successWords.any(line.contains));

/// 有标签金额时只用标签金额；否则用全部非营销金额。
/// 结果必须恰好一个且大于 0，否则不猜。
List<Money> _amountCandidates(List<String> lines) {
  final labelled = <Money>[];
  final unlabelled = <Money>[];

  for (final line in lines) {
    var hasLabel = false;
    for (final label in _amountLabels) {
      final rest = _textAfter(line, label);
      if (rest == null) continue;
      hasLabel = true;
      final text = _firstBareAmount(rest);
      if (text == null) continue;
      final amount = Money.tryParse(text);
      if (amount != null) labelled.add(amount);
    }
    if (hasLabel) continue;
    if (_marketingWords.any(line.contains)) continue;
    for (final text in _amountTextsIn(line)) {
      final amount = Money.tryParse(text);
      if (amount != null) unlabelled.add(amount);
    }
  }

  return labelled.isNotEmpty ? labelled : unlabelled;
}

String _counterpartyOf(List<String> lines) {
  for (final line in lines) {
    for (final label in _counterpartyLabels) {
      final value = _textAfter(line, label);
      if (value != null) return value;
    }
  }
  return '';
}

DateTime? _explicitTimeOf(List<String> lines) {
  for (final line in lines) {
    for (final label in _timeLabels) {
      final rest = _textAfter(line, label);
      if (rest == null) continue;
      final match = _dateTime.firstMatch(rest);
      if (match == null) continue;
      return DateTime(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
        int.parse(match.group(4) ?? '0'),
        int.parse(match.group(5) ?? '0'),
        int.parse(match.group(6) ?? '0'),
      );
    }
  }
  return null;
}

String? _explicitOrderIdOf(List<String> lines) {
  for (final line in lines) {
    for (final label in _orderIdLabels) {
      final rest = _textAfter(line, label);
      if (rest == null) continue;
      return _orderIdValue.firstMatch(rest)?.group(0);
    }
  }
  return null;
}

CsvParseResult parsePaymentPage(
  PaymentPageText page, {
  required DateTime recordedAt,
}) {
  final isWechat = page.packageName == _wechatPackage;
  final isAlipay = page.packageName == _alipayPackage;
  if (!isWechat && !isAlipay) {
    return _issue('来源', '不支持的页面来源「${page.packageName}」');
  }

  // 历史/详情页也会显示金额甚至成功字样，先按 Activity 排除。
  if (_historyActivity.hasMatch(page.activity)) {
    return _issue('页面', '不是支付结果页：历史账单页「${page.activity}」');
  }

  final lines = [
    for (final line in page.lines)
      if (line.trim().isNotEmpty) line.trim(),
  ];

  final reject = _rejectWordOf(lines);
  if (reject != null) {
    return _issue('页面', '不是支付结果页：出现「$reject」');
  }
  if (!_hasSuccessWord(lines)) {
    return _issue('页面', '不是支付结果页：没有成功提示');
  }

  final candidates = _amountCandidates(lines);
  final distinct = {for (final amount in candidates) amount.cents};
  if (distinct.length != 1 || distinct.single <= 0) {
    final shown = distinct.isEmpty
        ? '未识别到金额'
        : '金额不唯一：${distinct.map((cents) => Money(cents)).join('、')}';
    return _issue('金额', shown);
  }

  final explicitTime = _explicitTimeOf(lines);
  final counterparty = _counterpartyOf(lines);
  final orderId = (_explicitOrderIdOf(lines) ?? page.orderId)?.trim();
  final inflow = lines.any((line) => _inflowWords.any(line.contains));

  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint: isWechat ? '零钱' : '支付宝余额',
        occurredAt: explicitTime ?? recordedAt,
        amountCents: distinct.single,
        direction: inflow ? Direction.inflow : Direction.outflow,
        counterparty: counterparty,
        description: isWechat ? '微信支付页面' : '支付宝页面',
        externalId: orderId == null || orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
        timeExplicit: explicitTime != null,
        counterpartyExplicit: counterparty.isNotEmpty,
      ),
    ],
  );
}
