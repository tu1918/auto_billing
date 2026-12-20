import '../../core/money.dart';
import '../accounts.dart';
import '../model/draft.dart';
import '../model/page_text.dart';
import '../model/payment_method.dart';
import '../model/time_window.dart';
import 'alipay_balance_recharge.dart';
import 'alipay_payment_method.dart';
import 'csv_result.dart';
import 'page_rules.dart';
import 'payment_method_recognizers.dart';

const paymentPageParserVersion = 21;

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
];

final _historyActivity = RegExp(
  pageHistoryActivityPattern,
  caseSensitive: false,
);

const _amountLabels = [
  '实付款',
  '实付',
  '实付金额',
  '实际付款',
  '实际支付',
  '支付金额',
  '付款金额',
  '交易金额',
  '转账金额',
  '收款金额',
  '支出金额',
  '收入金额',
  '支出',
  '收入',
];

/// 订单原价、优惠前金额：结果页会同时显示原价和实付，不能当支付金额。
const _originalAmountLabels = ['订单金额', '商品金额', '商品总价', '原价'];

const _marketingWords = [
  '优惠',
  '红包',
  '立减',
  '积分',
  '返现',
  '优惠券',
  '代金券',
  '抵扣',
  '补贴',
  '满减',
  '折扣',
  '领券',
  '领取',
  '奖励',
];

/// 付款方是「自己」，收款方/商户才是对方。支出优先取对方，收入优先取付款方。
const _outflowCounterpartyLabels = [
  '商户全称',
  '商户名称',
  '收款方全称',
  '收款方',
  '收款人',
  '转账给',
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

/// 收银台结果页会把付款方式单独显示一行，没有「付款方式」标签。
const _knownPayMethods = ['支付宝小荷包', '余额宝', '零钱通', '账户余额', '支付宝余额', '花呗', '零钱'];

const _timeLabels = ['支付时间', '付款时间', '交易时间', '转账时间', '完成时间'];

/// 只有创建 / 下单时间的页面：钱要到之后才动账，时间区间只能往后延伸。
const _createdTimeLabels = ['创建时间', '下单时间'];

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

/// 这些词能证明页面可记，但不应作为金额锚点。例如“等待确认收货”下面是
/// 实付金额，再下面是折扣；如果拿它找邻近金额，会把折扣也算进来。
final _amountAnchorPrompts = <String>[
  for (final prompt in pagePrompts)
    if (prompt != '等待确认收货') prompt,
];

/// 带货币符号或「元」的金额。日期、单号里的数字因此不会被当成金额。
final _currencyAmount = RegExp(
  r'(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)|([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*元',
);

/// 标签后面直接跟数字时没有货币标记，按紧邻的数值读。
final _bareAmount = RegExp(r'([0-9][0-9,]*(?:\.[0-9]{1,2})?)');

/// 整行只有一个金额时按金额读，例如「支付成功」下面的「2.00」。
/// OCR 结果页常把支出显示成「-19.30」，负号不改变这笔金额本身。
final _bareAmountLine = RegExp(r'^[+]?[-−－]?[0-9][0-9,]*\.[0-9]{1,2}$');

/// OCR 把优惠和实付挤在同一行时（饿了么订单页的「总优惠￥9.4实付￥21.8」），
/// 标签不在行首，_valueAt 读不到。标签按长度倒序拼接，只取标签后紧跟的
/// 货币金额，避免把同一行里的优惠金额当成实付。
final _midLineLabelledAmount = RegExp(
  '(${([..._amountLabels]..sort((a, b) => b.length.compareTo(a.length))).join('|')})'
  r'[\s:：·•]*(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
);

/// 无障碍节点会把「¥」和数字拆成两行或两段。
final _currencyOnlyLine = RegExp(r'[¥￥]$');

/// 整行是带负号的货币金额（账单详情头部的「-¥1.90」）。
final _signedCurrencyLine = RegExp(
  r'^[-−－]\s*(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)$',
);

/// 上下文锚定使用的标签不包含裸「支出 / 收入」：压缩成一行后它们容易
/// 出现在「本月统计支出」这类非金额字段里，误当实付标签。
const _flatContextPaidAmountLabels = [
  '实付款',
  '实付金额',
  '实际付款',
  '实际支付',
  '支付金额',
  '付款金额',
  '交易金额',
  '转账金额',
  '收款金额',
  '支出金额',
  '收入金额',
  '实付',
];

const _flatAmountFieldLabels = [
  '付款方式',
  '支付方式',
  '扣款方式',
  '付款账户',
  '支付账户',
  '支付渠道',
  '支付时间',
  '付款时间',
  '交易时间',
  '完成时间',
  '商户全称',
  '商户名称',
  '收款方全称',
  '收款方',
];

final _whitespace = RegExp(r'[\s\u00A0\u3000]+');
final _flatAmountPattern = r'[-−－]?([0-9][0-9,]*(?:\.[0-9]{1,2})?)';

String _orderedAlternatives(List<String> values) =>
    (values.toList()..sort((a, b) => b.length.compareTo(a.length))).join('|');

final _flatLabelledAmount = RegExp(
  '(${_orderedAlternatives(_flatContextPaidAmountLabels)})'
  r'[:：·•]?(?:¥|￥)?'
  '$_flatAmountPattern',
);
final _flatPromptAmount = RegExp(
  '(${_orderedAlternatives(_amountAnchorPrompts)})'
  r'[:：·•]?(?:¥|￥)?'
  '$_flatAmountPattern',
);
final _flatMoneyBeforeContext = r'(?:(?:¥|￥)|(?=[-−－]?[0-9][0-9,]*元))';
final _flatAmountBeforePrompt = RegExp(
  '$_flatMoneyBeforeContext$_flatAmountPattern'
  '[:：·•]?(${_orderedAlternatives(_amountAnchorPrompts)})',
);
final _flatAmountBeforeField = RegExp(
  '$_flatMoneyBeforeContext$_flatAmountPattern'
  '[:：·•]?[^0-9¥￥]{0,24}(${_orderedAlternatives(_flatAmountFieldLabels)})',
);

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
  ..._originalAmountLabels,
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
    pagePrompts.any(line.contains) ||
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
    lines.any((line) => pagePrompts.any(line.contains));

/// 独立账单详情截图不一定写“支付成功”；付款时间和付款方式同时存在，
/// 且后续还能读出唯一金额时，已经足以证明钱在截图前真实支付过。
bool _hasCompleteDetailEvidence(List<String> lines) {
  bool hasAny(List<String> labels) =>
      lines.any((line) => labels.any((label) => _startsWithLabel(line, label)));
  return hasAny(_timeLabels) && hasAny(_paymentMethodLabels);
}

/// 减号在货币符号前：结果页上的「-￥0.08」是优惠，不是这笔支付。
bool _isNegativeAt(String line, int index) {
  var cursor = index - 1;
  while (cursor >= 0 && line[cursor].trim().isEmpty) {
    cursor--;
  }
  if (cursor < 0) return false;
  final char = line[cursor];
  return char == '-' || char == '−' || char == '－';
}

List<Money> _amountsInLine(String line) {
  final result = <Money>[];
  for (final match in _currencyAmount.allMatches(line)) {
    if (_isNegativeAt(line, match.start)) continue;
    final text = match.group(1) ?? match.group(2);
    final amount = text == null ? null : Money.tryParse(text);
    if (amount != null && amount.cents > 0) result.add(amount);
  }
  return result;
}

/// 整行只有一个数字时它才是金额，避免把日期、单号、年份读成钱。
Money? _bareAmountOfLine(String line) {
  if (!_bareAmountLine.hasMatch(line)) return null;
  final amount = Money.tryParse(line.replaceAll(RegExp(r'[+−－-]'), ''));
  return amount == null || amount.cents <= 0 ? null : amount;
}

bool _isNoiseAmountLine(String line) =>
    _marketingWords.any(line.contains) ||
    _originalAmountLabels.any((label) => _startsWithLabel(line, label));

/// 账单详情常把「焕新折扣」「优惠」等标签和负数金额拆成两行。
/// 紧跟在营销标签后的独立金额仍然是折扣，不是实付。
bool _followsNoiseLabel(List<String> lines, int index) {
  for (var cursor = index - 1; cursor >= 0; cursor--) {
    final line = lines[cursor].trim();
    if (line.isEmpty) continue;
    return _isNoiseAmountLine(line);
  }
  return false;
}

/// 无障碍节点会把「¥」和数字拆成两行，先拼回去再找金额。
List<String> _joinCurrencyLines(List<String> lines) {
  final joined = <String>[];
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final next = index + 1 < lines.length ? lines[index + 1] : '';
    if (_currencyOnlyLine.hasMatch(line) && _bareAmountLine.hasMatch(next)) {
      joined.add('$line$next');
      index++;
    } else {
      joined.add(line);
    }
  }
  return joined;
}

/// 「支付成功￥49.92」这种成功词和金额在同一行，是最强的实付证据。
List<Money> _successAnchoredAmounts(List<String> lines) {
  final result = <Money>[];
  for (final line in lines) {
    if (!_amountAnchorPrompts.any(line.contains)) continue;
    result.addAll(_amountsInLine(line));
  }
  return result;
}

/// 成功词相邻的一行有金额时用它；向两边最多看三行，遇到营销金额就跳过。
List<Money> _successAdjacentAmounts(List<String> lines) {
  final joined = _joinCurrencyLines(lines);
  final result = <Money>[];
  for (var index = 0; index < joined.length; index++) {
    if (!_amountAnchorPrompts.any(joined[index].contains)) continue;
    result.addAll(_firstAmountAround(joined, index, 1));
    result.addAll(_firstAmountAround(joined, index, -1));
  }
  return result;
}

List<Money> _firstAmountAround(List<String> lines, int index, int step) {
  for (
    var cursor = index + step;
    cursor >= 0 && cursor < lines.length;
    cursor += step
  ) {
    final line = lines[cursor];
    if (line.isEmpty || _isNoiseAmountLine(line)) continue;
    final amounts = _amountsInLine(line);
    if (amounts.isNotEmpty) return amounts;
    final bare = _bareAmountOfLine(line);
    if (bare != null) return [bare];
    if ((cursor - index).abs() >= 3) break;
  }
  return const [];
}

/// 有标签金额时只用标签金额；「实付款 12.00」优先于页面上的原价与优惠。
List<Money> _labelledAmounts(List<String> lines) {
  final result = <Money>[];
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    var matchedPrefix = false;
    for (final label in _amountLabels) {
      final value = _valueAt(lines, index, label);
      if (value == null) continue;
      matchedPrefix = true;
      final text = _firstBareAmount(value);
      if (text == null) continue;
      final amount = Money.tryParse(text);
      if (amount != null && amount.cents > 0) result.add(amount);
    }
    if (matchedPrefix) continue;
    // 标签不在行首时（「总优惠￥9.4实付￥21.8」）按行内标签补取实付。
    for (final match in _midLineLabelledAmount.allMatches(line)) {
      final amount = Money.tryParse(match.group(2)!);
      if (amount != null && amount.cents > 0) result.add(amount);
    }
  }
  return result;
}

/// 没有任何标签和成功词时，退回页面上的全部正经金额。
List<Money> _plainAmounts(List<String> lines) {
  final result = <Money>[];
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (_isNoiseAmountLine(line) || _followsNoiseLabel(lines, index)) continue;
    if (_allLabels.any((label) => _startsWithLabel(line, label))) continue;
    result.addAll(_amountsInLine(line));
    final bare = _bareAmountOfLine(line);
    if (bare != null) result.add(bare);
  }
  return result;
}

/// 先把几何行压成一行并去掉空白，再用稳定上下文锚定金额。
/// 版式把「支付成功 / ¥9.80」拆成几行、中间加多少推荐位，都不影响锚点。
String _flattenPageText(List<String> lines) =>
    lines.map((line) => line.replaceAll(_whitespace, '')).join();

List<Money> _flatContextAnchoredAmounts(List<String> lines) {
  final flat = _flattenPageText(lines);

  List<Money> amounts(RegExp regex, int group) {
    final result = <Money>[];
    for (final match in regex.allMatches(flat)) {
      final amount = Money.tryParse(match.group(group) ?? '');
      if (amount != null && amount.cents > 0) result.add(amount);
    }
    return result;
  }

  final pools = [
    amounts(_flatLabelledAmount, 2),
    [...amounts(_flatPromptAmount, 2), ...amounts(_flatAmountBeforePrompt, 1)],
    amounts(_flatAmountBeforeField, 1),
  ];
  for (final pool in pools) {
    if (pool.isNotEmpty) return pool;
  }
  return const [];
}

/// 按证据强度取第一组非空金额：压缩上下文 > 成功词同行 > 标签 >
/// 成功词邻行 > 全页。结果必须恰好一个且大于 0，否则不猜。
///
/// 唯一例外是账单详情的版式：实付写在「交易成功」上方，下方是
/// 「订单金额 / 红包 / 立减」明细。成功词邻行会把两侧都收进来，
/// 这时头部金额就是实付，不必再让用户在原价与实付之间选一次。
List<Money> _amountCandidates(List<String> lines) {
  final pools = [
    _flatContextAnchoredAmounts(lines),
    _successAnchoredAmounts(lines),
    _labelledAmounts(lines),
    _successAdjacentAmounts(lines),
    _plainAmounts(lines),
  ];
  for (final pool in pools) {
    final distinct = <int, Money>{};
    for (final amount in pool) {
      if (amount.cents > 0) distinct[amount.cents] = amount;
    }
    if (distinct.isEmpty) continue;
    if (distinct.length > 1) {
      final header = _headerAmountOf(lines);
      if (header != null) {
        final picked = distinct[header.cents];
        if (picked != null) return [picked];
      }
    }
    return distinct.values.toList();
  }
  return const [];
}

/// 成功词上方最近的那个独立金额，也就是账单详情头部的实付。
/// 上方是标签、优惠行，或者读不出唯一金额时返回 null，仍按候选处理。
Money? _headerAmountOf(List<String> lines) {
  final joined = _joinCurrencyLines(lines);
  for (var index = 0; index < joined.length; index++) {
    if (!_amountAnchorPrompts.any(joined[index].contains)) continue;
    var seen = 0;
    for (var cursor = index - 1; cursor >= 0 && seen < 3; cursor--) {
      final line = joined[cursor];
      if (line.isEmpty) continue;
      seen++;
      if (_isNoiseAmountLine(line)) return null;
      if (_allLabels.any((label) => _startsWithLabel(line, label))) return null;
      final bare = _bareAmountOfLine(line);
      if (bare != null) return bare;
      final signed = _signedCurrencyLine.firstMatch(line);
      if (signed != null) return Money.tryParse(signed.group(1)!);
      final amounts = _amountsInLine(line);
      return amounts.length == 1 ? amounts.single : null;
    }
    return null;
  }
  return null;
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

final _bankCardLine = RegExp(r'^[^\s]+(?:储蓄卡|信用卡|银行卡)(?:\([^)]*\)|（[^）]*）)?$');

String? _paymentMethodOf(List<String> lines) {
  for (final label in _paymentMethodLabels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label);
      if (value != null) return value;
    }
  }
  for (final line in lines) {
    for (final method in _knownPayMethods) {
      if (line == method || line.startsWith('$method ')) {
        return method;
      }
      if (line.startsWith('$method(') || line.startsWith('$method（')) {
        return line;
      }
    }
    if (_bankCardLine.hasMatch(line)) return line;
  }
  return null;
}

/// 原文时间的精度决定区间宽度：写到秒是点，只有分钟补一分钟，只有日期补一天。
({DateTime at, Duration band})? _parseDateTime(
  String text,
  DateTime recordedAt,
) {
  final full = _dateTime.firstMatch(text);
  if (full != null) {
    final at = DateTime(
      int.parse(full.group(1)!),
      int.parse(full.group(2)!),
      int.parse(full.group(3)!),
      int.parse(full.group(4) ?? '0'),
      int.parse(full.group(5) ?? '0'),
      int.parse(full.group(6) ?? '0'),
    );
    final band = full.group(6) != null
        ? Duration.zero
        : full.group(4) != null
        ? const Duration(minutes: 1)
        : const Duration(days: 1);
    return (at: at, band: band);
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
  final band = monthDay.group(5) != null
      ? Duration.zero
      : monthDay.group(3) != null
      ? const Duration(minutes: 1)
      : const Duration(days: 1);
  return (at: parsed, band: band);
}

final class _TimeHit {
  const _TimeHit(this.at, {required this.created, required this.band});

  final DateTime at;
  final bool created;
  final Duration band;
}

_TimeHit? _explicitTimeOf(List<String> lines, DateTime recordedAt) {
  for (final (labels, created) in [
    (_timeLabels, false),
    (_createdTimeLabels, true),
  ]) {
    for (final label in labels) {
      for (var index = 0; index < lines.length; index++) {
        final value = _valueAt(lines, index, label, maxFollowLines: 2);
        if (value == null) continue;
        final parsed = _parseDateTime(value, recordedAt);
        if (parsed != null) {
          return _TimeHit(parsed.at, created: created, band: parsed.band);
        }
      }
    }
  }
  return null;
}

/// 页面时间的置信区间：交易时间是点（秒级时），只有分钟时往前补一分钟；
/// 创建 / 下单时间只给出起点；没有交易时间的结果页用「事件在采集之前」。
TimeWindow? _windowOf(
  _TimeHit? hit,
  PaymentPageText page,
  DateTime recordedAt,
) {
  if (hit != null) {
    if (hit.created) return TimeWindow(hit.at, hit.at.add(createdToPaid));
    if (hit.band > Duration.zero)
      return TimeWindow(hit.at, hit.at.add(hit.band));
    return TimeWindow.point(hit.at);
  }
  if (page.enrichment ||
      page.pageKind == PageKind.detail ||
      page.pageKind == PageKind.history) {
    return null;
  }
  return TimeWindow(recordedAt.subtract(captureLag), recordedAt);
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

/// 取消付款的结果页：不生成流水，只把这次支付尝试标成取消，
/// 让采集层清空「当前识别的账户」。
CsvParseResult? paymentCancelResult(PaymentPageText page) {
  if (page.enrichment) return null;
  // 页面类型由传输层明确标成 cancel 时直接采信；旧事件没有 pageKind
  // 才按文字判断。同时带成功词的页面仍按成功页处理，避免吞掉正常流水。
  if (page.pageKind != PageKind.cancel) {
    if (!isPaymentCancelPage(page.lines)) return null;
    if (_hasSuccessWord(page.lines)) return null;
  }
  final platform =
      paymentPlatformOfPage(page.packageName, page.activity) ??
      paymentPlatformOfChannel(pageSourceOf(page.packageName)?.channel);
  return CsvParseResult(
    paymentOutcome: platform == null
        ? null
        : PaymentOutcomeObservation(
            platform: platform,
            outcome: PaymentOutcome.cancel,
          ),
  );
}

CsvParseResult parsePaymentPage(
  PaymentPageText page, {
  required DateTime recordedAt,
}) {
  final source =
      pageSourceOf(page.packageName) ??
      pageSourceFromHint(page.sourceHint) ??
      (page.manualRecognition ? manualPageSource : null);
  if (source == null) {
    return _issue('来源', '不支持的页面来源「${page.packageName}」');
  }
  final cancel = paymentCancelResult(page);
  if (cancel != null) return cancel;
  final isAlipay = source.channel == 'alipay';

  // 历史页只用于浏览，不产生流水。详情页可能是独立截图里唯一的主证据，
  // 具备完整支付字段时正常生成草稿，后续由去重合并负责补全已有流水。
  if (!page.enrichment) {
    final history =
        page.pageKind == PageKind.history ||
        (page.pageKind == null && _historyActivity.hasMatch(page.activity));
    if (history) {
      return _issue('页面', '不是支付结果页：历史账单页「${page.activity}」');
    }
    // 手动转账详情可能没有「支付成功」，通用解析器按 pageKind 放行；
    // 来源提示只影响渠道配置，不影响页面信息识别。
    // 用户主动提交的截图（分享、快捷指令）根本没有 Activity 上下文，不能因为
    // 缺结果页 Activity 就拒收；是不是支付页交给后面的字段证据判断。
    if (page.pageKind != PageKind.transferDetail &&
        page.pageKind == null &&
        !page.manualRecognition &&
        !source.matchesActivity(page.activity)) {
      return _issue('页面', '不是支付结果页：非结果页 Activity「${page.activity}」');
    }
  }

  final lines = [
    for (final line in page.lines)
      if (line.trim().isNotEmpty) line.trim(),
  ];
  final hiddenLines = [
    for (final line in page.hiddenLines)
      if (line.trim().isNotEmpty) line.trim(),
  ];

  final reject = _rejectWordOf(lines);
  if (reject != null) {
    return _issue('页面', '不是支付结果页：出现「$reject」');
  }
  final completeDetail =
      page.pageKind == PageKind.detail && _hasCompleteDetailEvidence(lines);
  // 用户主动分享的截图不一定停在支付结果页：订单详情里的「实付」也可以是
  // 唯一可信的金额证据。渠道自动化仍保留结果页闸门，避免把浏览页当流水。
  if (!page.enrichment &&
      !page.manualRecognition &&
      page.pageKind != PageKind.transferDetail &&
      !_hasSuccessWord(lines) &&
      !completeDetail) {
    return _issue('页面', '不是支付结果页：没有成功提示');
  }

  final candidates = _amountCandidates(lines);
  final distinct = {for (final amount in candidates) amount.cents};
  late final int amountCents;
  late final List<int> amountCandidatesCents;
  if (page.enrichment) {
    // 详情页可能不展示金额，也可能同时展示原价与实付；补充证据不靠金额记账。
    amountCents = distinct.length == 1 ? distinct.single : 0;
    amountCandidatesCents = const [];
  } else {
    if (distinct.isEmpty) return _issue('金额', '未识别到金额');
    if (distinct.length > 1) {
      // 不替用户猜。保留所有正数候选，由待入账卡片让用户明确选择；
      // 选择前草稿金额为 0，不会把任何一个候选提前计入余额或统计。
      amountCents = 0;
      amountCandidatesCents = List.unmodifiable(distinct);
    } else {
      amountCents = distinct.single;
      amountCandidatesCents = const [];
    }
  }

  final balanceRecharge =
      source.appliesBalanceRecharge && isAlipayBalanceRecharge(lines.join(' '));
  final inflow =
      balanceRecharge || lines.any((line) => _inflowWords.any(line.contains));
  // 不可见节点只补标识字段：订单号与时间。金额、方向、对方仍只看可见文字。
  final timeHit =
      _explicitTimeOf(lines, recordedAt) ??
      (hiddenLines.isEmpty ? null : _explicitTimeOf(hiddenLines, recordedAt));
  final explicitTime = timeHit?.at;
  final counterparty = _counterpartyOf(lines, inflow: inflow);
  final orderId =
      (_explicitOrderIdOf(lines) ??
              _explicitOrderIdOf(hiddenLines) ??
              page.orderId)
          ?.trim();
  final method = _paymentMethodOf(lines);
  // 节点里常把按钮文案和账户挤在一起（「花呗 查看扣款顺序」），
  // 账户只取第一段，避免同一种支付方式被拆成两个账户。
  final methodToken = method?.split(RegExp(r'\s+')).first.trim();
  final hintToken = page.paymentMethodHint?.method
      .split(RegExp(r'\s+'))
      .first
      .trim();
  // 余额充值页通常不写「交易对方」：入账目标是支付宝余额，付款方式就是资金来源。
  // 没有显式对方时用付款卡补上，详情才不会只剩「未提供」，也便于与银行卡流水配对。
  final effectiveCounterparty = counterparty.isNotEmpty
      ? counterparty
      : balanceRecharge
      ? (methodToken ?? '')
      : '';
  final fallback = source.defaultAccount;
  // 充值的付款方式只是出资来源，入账目标是支付宝余额。
  final selectedToken = methodToken == null || methodToken.isEmpty
      ? hintToken
      : methodToken;
  final fundingMethod = selectedToken == null || selectedToken.isEmpty
      ? null
      : isAlipay
      ? alipayFundingAccountOf(selectedToken)
      : selectedToken;
  final funding =
      fundingMethod == null || isChannelOnlyPaymentMethod(fundingMethod)
      ? null
      : fundingMethod;
  final accountHint = balanceRecharge ? fallback : (funding ?? fallback);
  // 付款方式由用户在收银台亲自选择（点击或页面默认展示），支付成功后
  // 直接落到该账户；只有完全没识别到方式时才退回默认账户并保持未读。
  final accountInferred = !balanceRecharge && funding == null;
  // 提现到银行卡是户间转移，不是支出。
  final withdrawal = lines.any(
    (line) => line.contains('提现到') || line.contains('提现说明'),
  );

  final platform =
      paymentPlatformOfPage(page.packageName, page.activity) ??
      paymentPlatformOfChannel(source.channel);
  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint: accountHint,
        occurredAt: explicitTime ?? recordedAt,
        timeWindow: _windowOf(timeHit, page, recordedAt),
        amountCents: amountCents,
        amountCandidatesCents: amountCandidatesCents,
        direction: inflow ? Direction.inflow : Direction.outflow,
        counterparty: effectiveCounterparty,
        description: '${source.label}页面',
        externalId: orderId == null || orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: balanceRecharge || withdrawal
            ? FlowHint.transfer
            : FlowHint.none,
        rowIndex: 0,
        timeExplicit: explicitTime != null,
        counterpartyExplicit: effectiveCounterparty.isNotEmpty,
        accountInferred: accountInferred,
        layer: PaymentLayer.payment,
        channel: source.channel,
        visitId: page.visitId,
        enrichmentOnly: page.enrichment,
      ),
    ],
    // 成功页消费掉收银台上识别的账户，避免套用到下一笔支付。
    paymentOutcome: page.enrichment || platform == null
        ? null
        : PaymentOutcomeObservation(
            platform: platform,
            outcome: PaymentOutcome.success,
          ),
  );
}
