import '../../core/money.dart';
import '../model/draft.dart';
import '../model/page_text.dart';
import 'csv_result.dart';

const paymentPageParserVersion = 2;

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

/// 支付宝首页、消息列表、聊天页不是支付结果页；首页的消息卡片会带
/// 「付款成功￥xx」和「N小时前」，只看成功词会把它当成一笔新支付。
final _nonResultAlipayActivity = RegExp(
  r'alipaylogin|launcher|messagebox|chat|conversation',
  caseSensitive: false,
);

const _amountLabels = ['实付款', '实付金额', '实际支付', '支付金额', '付款金额', '转账金额', '收款金额'];

const _marketingWords = ['优惠', '红包', '立减', '积分', '返现', '优惠券', '抵扣'];

/// 付款方是「自己」，收款方/商户才是对方。支出优先取对方，收入优先取付款方。
const _outflowCounterpartyLabels = [
  '商户全称',
  '商户名称',
  '收款方全称',
  '收款方',
  '收款人',
  '交易对方',
  '对方名称',
  '付款方全称',
  '付款方',
  '付款人',
];

const _inflowCounterpartyLabels = [
  '付款方全称',
  '付款方',
  '付款人',
  '交易对方',
  '对方名称',
  '收款方全称',
  '收款方',
  '收款人',
  '商户全称',
  '商户名称',
];

const _paymentMethodLabels = ['付款方式', '支付方式', '扣款方式', '付款账户', '支付账户', '支付渠道'];

const _timeLabels = ['支付时间', '付款时间', '交易时间', '转账时间', '完成时间', '创建时间'];

const _orderIdLabels = [
  '交易单号',
  '交易号',
  '转账单号',
  '订单号',
  '订单编号',
  '商户单号',
  '商家订单号',
  '流水号',
];

const _inflowWords = ['收款到账', '收款成功'];

/// 带货币符号或「元」的金额。日期、单号里的数字因此不会被当成金额。
final _currencyAmount = RegExp(
  r'(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)|([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*元',
);

/// 标签后面直接跟数字时没有货币标记，按紧邻的数值读。
final _bareAmount = RegExp(r'([0-9][0-9,]*(?:\.[0-9]{1,2})?)');

/// 带年份的日期；时间部分可有可无。
final _dateTime = RegExp(
  r'(\d{4})\s*[-/年.]\s*(\d{1,2})\s*[-/月.]\s*(\d{1,2})\s*日?'
  r'(?:\s*(\d{1,2})[:时点](\d{2})(?::(\d{2}))?)?',
);

/// 账单页常把年份省掉，只写「11月9日 10:30」。
final _monthDayTime = RegExp(
  r'(\d{1,2})\s*月\s*(\d{1,2})\s*日?\s*'
  r'(?:(\d{1,2})[:时点](\d{2})(?::(\d{2}))?)?',
);

final _orderIdValue = RegExp(r'[A-Za-z0-9][A-Za-z0-9_-]*');

const _labelSeparators = {':', '：', '·', '•'};

final _allLabels = <String>{
  ..._amountLabels,
  ..._paymentMethodLabels,
  ..._outflowCounterpartyLabels,
  ..._inflowCounterpartyLabels,
  ..._timeLabels,
  ..._orderIdLabels,
};

CsvParseResult _issue(String field, String message) => CsvParseResult(
  issues: [ParseIssue(rowIndex: 0, field: field, message: message)],
);

String _stripSeparators(String text) {
  var rest = text.trimLeft();
  while (rest.isNotEmpty && _labelSeparators.contains(rest[0])) {
    rest = rest.substring(1).trimLeft();
  }
  return rest.trim();
}

/// 标签必须从行首开始。有分隔符时直接成立；没有分隔符时，
/// 只有当没有更长的标签匹配这一行，才把后面的文字当成值。
/// 这样「付款方式」不会被「付款方」吃掉后半截「式」，
/// 「收款方张三」这种单节点写法又仍能解析。
bool _startsWithLabel(String line, String label) {
  if (!line.startsWith(label)) return false;
  if (line.length == label.length) return true;
  final next = line[label.length];
  if (next.trim().isEmpty || _labelSeparators.contains(next)) return true;
  return !_allLabels.any(
    (other) => other.length > label.length && line.startsWith(other),
  );
}

/// 下一行如果已经是另一个字段、营销金额或页面提示语，
/// 就不能把它当成本字段的值（例如「实付款」下面是「优惠 3.00」）。
bool _looksLikeFieldBoundary(String line) =>
    _marketingWords.any(line.contains) ||
    _successWords.any(line.contains) ||
    _rejectWords.any(line.contains) ||
    _allLabels.any((label) => _startsWithLabel(line, label));

/// 无障碍节点会把标签和值拆成两行，所以标签行本身没有值时要读下一行。
/// [maxFollowLines] 让时间可以把「日期」和「时:分」两行拼起来。
String? _valueAt(
  List<String> lines,
  int index,
  String label, {
  int maxFollowLines = 1,
}) {
  final line = lines[index];
  if (!_startsWithLabel(line, label)) return null;

  final inline = _stripSeparators(line.substring(label.length));
  if (inline.isNotEmpty) return inline;

  final parts = <String>[];
  for (var i = index + 1; i < lines.length; i++) {
    final next = lines[i].trim();
    if (next.isEmpty) continue;
    if (_looksLikeFieldBoundary(next)) break;
    parts.add(next);
    if (parts.length >= maxFollowLines) break;
  }
  return parts.isEmpty ? null : parts.join(' ');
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

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    var hasLabel = false;
    for (final label in _amountLabels) {
      final value = _valueAt(lines, index, label);
      if (value == null) continue;
      hasLabel = true;
      final text = _firstBareAmount(value);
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

/// 按标签优先级逐行找；支出先找收款方/商户，收入先找付款方。
String _counterpartyOf(List<String> lines, {required bool inflow}) {
  final labels = inflow
      ? _inflowCounterpartyLabels
      : _outflowCounterpartyLabels;
  for (final label in labels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label);
      if (value != null) return value;
    }
  }
  return '';
}

String? _paymentMethodOf(List<String> lines) {
  for (final label in _paymentMethodLabels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label);
      if (value != null) return value;
    }
  }
  return null;
}

DateTime? _parseDateTime(String text, DateTime recordedAt) {
  final full = _dateTime.firstMatch(text);
  if (full != null) {
    return DateTime(
      int.parse(full.group(1)!),
      int.parse(full.group(2)!),
      int.parse(full.group(3)!),
      int.parse(full.group(4) ?? '0'),
      int.parse(full.group(5) ?? '0'),
      int.parse(full.group(6) ?? '0'),
    );
  }

  final monthDay = _monthDayTime.firstMatch(text);
  if (monthDay == null) return null;
  final month = int.parse(monthDay.group(1)!);
  final day = int.parse(monthDay.group(2)!);
  final hour = int.parse(monthDay.group(3) ?? '0');
  final minute = int.parse(monthDay.group(4) ?? '0');
  final second = int.parse(monthDay.group(5) ?? '0');

  var parsed = DateTime(recordedAt.year, month, day, hour, minute, second);
  // 1 月看去年 12 月的账单时，补出来的日期会跑到未来，往回收一年。
  if (parsed.difference(recordedAt) > const Duration(days: 1)) {
    parsed = DateTime(recordedAt.year - 1, month, day, hour, minute, second);
  }
  return parsed;
}

DateTime? _explicitTimeOf(List<String> lines, DateTime recordedAt) {
  for (final label in _timeLabels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label, maxFollowLines: 2);
      if (value == null) continue;
      final parsed = _parseDateTime(value, recordedAt);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

String? _explicitOrderIdOf(List<String> lines) {
  for (final label in _orderIdLabels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label);
      if (value == null) continue;
      return _orderIdValue.firstMatch(value)?.group(0);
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
  if (isAlipay && _nonResultAlipayActivity.hasMatch(page.activity)) {
    return _issue('页面', '不是支付结果页：支付宝首页/消息页「${page.activity}」');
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

  final inflow = lines.any((line) => _inflowWords.any(line.contains));
  final explicitTime = _explicitTimeOf(lines, recordedAt);
  final counterparty = _counterpartyOf(lines, inflow: inflow);
  final orderId = (_explicitOrderIdOf(lines) ?? page.orderId)?.trim();
  final method = _paymentMethodOf(lines);
  // 节点里常把按钮文案和账户挤在一起（「花呗 查看扣款顺序」），
  // 账户只取第一段，避免同一种支付方式被拆成两个账户。
  final accountHint = method == null
      ? (isWechat ? '零钱' : '支付宝余额')
      : method.split(RegExp(r'\s+')).first.trim();
  // 提现到银行卡是户间转移，不是支出。
  final withdrawal = lines.any(
    (line) => line.contains('提现到') || line.contains('提现说明'),
  );

  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint: accountHint,
        occurredAt: explicitTime ?? recordedAt,
        amountCents: distinct.single,
        direction: inflow ? Direction.inflow : Direction.outflow,
        counterparty: counterparty,
        description: isWechat ? '微信支付页面' : '支付宝页面',
        externalId: orderId == null || orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: withdrawal ? FlowHint.transfer : FlowHint.none,
        rowIndex: 0,
        timeExplicit: explicitTime != null,
        counterpartyExplicit: counterparty.isNotEmpty,
        layer: PaymentLayer.payment,
        channel: isWechat ? 'wechat' : 'alipay',
      ),
    ],
  );
}
