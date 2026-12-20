import '../../core/money.dart';
import '../accounts.dart';
import '../model/draft.dart';
import '../model/page_text.dart';
import '../model/payment_method.dart';
import '../model/time_window.dart';
import 'alipay_payment_method.dart';
import 'csv_result.dart';
import 'page_extension.dart';
import 'page_identity.dart';
import 'page_rules.dart';
import 'payment_method_recognizers.dart';

/// 扩展解释器。命中的页面完全按扩展里的声明解析；没命中返回 `null`，
/// 由调用方退回通用解析器。扩展只描述「怎么读」，不执行任何代码。
CsvParseResult? parseWithPageExtension(
  PaymentPageText page,
  List<PageExtension> extensions, {
  required DateTime recordedAt,
}) {
  if (extensions.isEmpty) return null;
  final source = pageSourceOf(page.packageName);
  final declaredActivities = <String>[
    for (final extension in extensions)
      if (extension.match.packageName == page.packageName)
        ...extension.match.activityContains,
  ];
  if (!page.enrichment && !page.manualRecognition) {
    // 适配文件点名的 Activity 优先于历史页正则，与传输层同一套规则；
    // 包名没在 page_rules.dart 登记时，只文件声明了就能解析。
    if (!declaredActivities.any(page.activity.contains)) {
      if (_historyActivity.hasMatch(page.activity)) return null;
      if (source != null && !source.matchesActivity(page.activity)) return null;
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

  final identity = resolvePageIdentity(page, extensions);
  final PageExtension extension;
  switch (identity) {
    case PageIdentityIdentified(extension: final identified):
      extension = identified;
    case PageIdentityAmbiguous(:final pageIds):
      return _issue('页面', '页面类型冲突：${pageIds.join('、')}');
    case PageIdentityIncomplete(:final message):
      return _issue('页面', message);
    case PageIdentityUnknown():
      // 兼容尚未迁移到 identity 的旧页面适配文件。新规则一旦声明表征，
      // 就只走上面的身份层，不再由任何字面量条件兜底决定页面类型。
      final legacy = [
        for (final candidate in extensions)
          if (candidate.identity.isEmpty &&
              candidate.match.matches(page, lines))
            candidate,
      ];
      if (legacy.isEmpty) return null;
      if (legacy.length > 1) {
        return _issue(
          '页面',
          '页面类型冲突：${legacy.map((item) => item.id).join('、')}',
        );
      }
      extension = legacy.single;
  }

  final reject = _rejectWordOf([
    ...extension.rejectWords,
    ..._safetyRejectWords,
  ], lines);
  if (reject != null) {
    return _issue('页面', '不是支付结果页：出现「$reject」');
  }
  if (!page.enrichment && !_anyContains(lines, extension.successWords)) {
    return _issue('页面', '不是支付结果页：没有扩展登记的提示词');
  }

  final allLabels = _allLabelsOf(extension);
  final amounts = _amountCandidates(lines, extension, allLabels);
  final distinct = {for (final amount in amounts) amount.cents};
  late final int amountCents;
  late final List<int> amountCandidatesCents;
  if (page.enrichment) {
    amountCents = distinct.length == 1 ? distinct.single : 0;
    amountCandidatesCents = const [];
  } else {
    if (distinct.isEmpty) return _issue('金额', '未识别到金额');
    if (distinct.length > 1) {
      amountCents = 0;
      amountCandidatesCents = List.unmodifiable(distinct);
    } else {
      amountCents = distinct.single;
      amountCandidatesCents = const [];
    }
  }

  final inflow = _directionOf(lines, extension.direction);
  final explicitMethod = _paymentMethodOf(lines, extension, allLabels);
  final hintMethod = page.paymentMethodHint?.method;
  final method = explicitMethod ?? hintMethod;
  final account = _accountOf(method, extension, source?.channel ?? '');
  final accountHint = account.hint;
  final timeHit =
      _explicitTimeOf(lines, extension, recordedAt) ??
      (hiddenLines.isEmpty
          ? null
          : _explicitTimeOf(hiddenLines, extension, recordedAt));
  final explicitTime = timeHit?.at;
  final counterparty = _counterpartyOf(
    lines,
    extension,
    inflow: inflow,
    allLabels: allLabels,
  );
  final orderId =
      (_explicitOrderIdOf(lines, extension.orderIdLabels) ??
              _explicitOrderIdOf(hiddenLines, extension.orderIdLabels) ??
              page.orderId)
          ?.trim();

  final channel = extension.channel ?? source?.channel;
  final platform =
      paymentPlatformOfPage(page.packageName, page.activity) ??
      paymentPlatformOfChannel(channel);
  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint: accountHint,
        occurredAt: explicitTime ?? recordedAt,
        timeWindow: _windowOf(timeHit, page, recordedAt),
        amountCents: amountCents,
        amountCandidatesCents: amountCandidatesCents,
        direction: inflow ? Direction.inflow : Direction.outflow,
        counterparty: counterparty,
        description: _descriptionOf(lines, extension, allLabels),
        externalId: orderId == null || orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: _anyContains(lines, extension.transferWhenAny)
            ? FlowHint.transfer
            : FlowHint.none,
        rowIndex: 0,
        timeExplicit: explicitTime != null,
        counterpartyExplicit: counterparty.isNotEmpty,
        accountInferred: account.inferred,
        layer: extension.layer,
        channel: channel,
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

CsvParseResult _issue(String field, String message) => CsvParseResult(
  issues: [ParseIssue(rowIndex: 0, field: field, message: message)],
);

final _historyActivity = RegExp(
  pageHistoryActivityPattern,
  caseSensitive: false,
);

/// 扩展只补充业务词；这些是任何结果页都不该记账的状态词。
const _safetyRejectWords = [
  '请输入支付密码',
  '确认支付',
  '确认付款',
  '支付失败',
  '交易关闭',
  '已退还',
  '退款中',
  '待支付',
];

const _uiActionWords = ['查看', '点击', '详情', '管理', '领取', '立即', '返回'];

final _currencyAmount = RegExp(
  r'(?:¥|￥)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)|([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*元',
);
final _bareAmount = RegExp(r'([0-9][0-9,]*(?:\.[0-9]{1,2})?)');
final _pageWhitespace = RegExp(r'[\s\u00A0\u3000]+');
final _bareAmountLine = RegExp(r'^[+\-−－]?[0-9][0-9,]*\.[0-9]{1,2}$');
final _currencyOnlyLine = RegExp(r'[¥￥]$');
final _orderIdValue = RegExp(r'[A-Za-z0-9][A-Za-z0-9_-]*');
final _bankCardLine = RegExp(r'^[^\s]+(?:储蓄卡|信用卡|银行卡)(?:\([^)]*\)|（[^）]*）)?$');
const _labelSeparators = {':', '：', '·', '•'};

final _dateTime = RegExp(
  r'(\d{4})\s*[-/年.]\s*(\d{1,2})\s*[-/月.]\s*(\d{1,2})\s*日?'
  r'(?:\s*(\d{1,2})[:时点](\d{2})(?::(\d{2}))?)?',
);
final _monthDayTime = RegExp(
  r'(\d{1,2})\s*月\s*(\d{1,2})\s*日?\s*'
  r'(?:(\d{1,2})[:时点](\d{2})(?::(\d{2}))?)?',
);

Set<String> _allLabelsOf(PageExtension extension) => {
  ...extension.amount.labels,
  ...extension.amount.originalLabels,
  ...extension.amount.noiseWords,
  ...extension.account.methodLabels,
  ...extension.counterparty.labels,
  ...extension.counterparty.inflowLabels,
  ...extension.description.labels,
  ...extension.timeLabels,
  ...extension.createdTimeLabels,
  ...extension.orderIdLabels,
};

bool _anyContains(List<String> lines, List<String> words) =>
    words.any((word) => lines.any((line) => line.contains(word)));

String? _rejectWordOf(List<String> words, List<String> lines) {
  for (final line in lines) {
    for (final word in words) {
      if (line.contains(word)) return word;
    }
  }
  return null;
}

bool _startsWithLabel(String line, String label, Set<String> allLabels) {
  if (!line.startsWith(label)) return false;
  if (line.length == label.length) return true;
  final next = line[label.length];
  if (next.trim().isEmpty || _labelSeparators.contains(next)) return true;
  return !allLabels.any(
    (other) => other.length > label.length && line.startsWith(other),
  );
}

String _stripSeparators(String text) {
  var rest = text.trimLeft();
  while (rest.isNotEmpty && _labelSeparators.contains(rest[0])) {
    rest = rest.substring(1).trimLeft();
  }
  return rest.trim();
}

bool _isBoundary(String line, PageExtension extension, Set<String> allLabels) =>
    extension.amount.noiseWords.any(line.contains) ||
    _anyContains([line], extension.successWords) ||
    _safetyRejectWords.any(line.contains) ||
    allLabels.any((label) => _startsWithLabel(line, label, allLabels));

String? _valueAt(
  List<String> lines,
  int index,
  String label,
  PageExtension extension,
  Set<String> allLabels, {
  int maxFollowLines = 1,
}) {
  final line = lines[index];
  if (!_startsWithLabel(line, label, allLabels)) return null;

  final inline = _stripSeparators(line.substring(label.length));
  if (inline.isNotEmpty) return inline;

  final parts = <String>[];
  for (var cursor = index + 1; cursor < lines.length; cursor++) {
    final next = lines[cursor].trim();
    if (next.isEmpty) continue;
    if (_isBoundary(next, extension, allLabels)) break;
    parts.add(next);
    if (parts.length >= maxFollowLines) break;
  }
  return parts.isEmpty ? null : parts.join(' ');
}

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

Money? _bareAmountOfLine(String line) {
  if (!_bareAmountLine.hasMatch(line)) return null;
  final amount = Money.tryParse(line.replaceAll(RegExp(r'^[+\-−－]'), ''));
  return amount == null || amount.cents <= 0 ? null : amount;
}

bool _isNoiseAmountLine(
  String line,
  PageExtension extension,
  Set<String> allLabels,
) =>
    extension.amount.noiseWords.any(line.contains) ||
    extension.amount.originalLabels.any(
      (label) => _startsWithLabel(line, label, allLabels),
    );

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

List<Money> _amountCandidates(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  if (extension.amount.regex.isNotEmpty) {
    return _regexAmounts(lines, extension.amount.regex);
  }

  final pools = <List<Money>>[
    if (extension.amount.successLine)
      _successAmounts(lines, extension.successWords),
    _labelledAmounts(lines, extension, allLabels),
    _adjacentAmounts(lines, extension.successWords, extension, allLabels),
    _plainAmounts(lines, extension, allLabels),
  ];

  for (final pool in pools) {
    final distinct = <int, Money>{
      for (final amount in pool)
        if (amount.cents > 0) amount.cents: amount,
    };
    if (distinct.isNotEmpty) return distinct.values.toList();
  }
  return const [];
}

/// 压缩文本保留行边界：金额和锚点可以跨行，但不能凭空拼出新标签。
String _compressedPageText(List<String> lines) =>
    [for (final line in lines) line.replaceAll(_pageWhitespace, '')].join('\n');

/// 页面专属金额正则。声明正则后金额只来自这里；捕获组交给 [Money]
/// 解析，避免把整段匹配里的锚点文字当金额。
const _amountRegexBudget = Duration(milliseconds: 50);
const _amountRegexTextMaxLength = 8000;

List<Money> _regexAmounts(
  List<String> lines,
  List<PageAmountPattern> patterns,
) {
  if (patterns.isEmpty) return const [];
  final text = _compressedPageText(lines);
  if (text.length > _amountRegexTextMaxLength) return const [];
  final clock = Stopwatch()..start();
  final result = <Money>[];
  for (final rule in patterns) {
    if (clock.elapsed >= _amountRegexBudget) break;
    for (final match in rule.pattern.allMatches(text)) {
      if (clock.elapsed >= _amountRegexBudget) break;
      final raw = match.group(1);
      final amount = raw == null ? null : Money.tryParse(raw);
      if (amount != null && amount.cents > 0) result.add(amount);
    }
  }
  return result;
}

List<Money> _successAmounts(List<String> lines, List<String> successWords) {
  final result = <Money>[];
  for (final line in lines) {
    if (!successWords.any(line.contains)) continue;
    result.addAll(_amountsInLine(line));
  }
  return result;
}

List<Money> _labelledAmounts(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  final result = <Money>[];
  for (var index = 0; index < lines.length; index++) {
    for (final label in extension.amount.labels) {
      final value = _valueAt(lines, index, label, extension, allLabels);
      if (value == null) continue;
      final match = _bareAmount.firstMatch(value);
      final text = match?.group(1);
      if (text == null) continue;
      final amount = Money.tryParse(text);
      if (amount != null && amount.cents > 0) result.add(amount);
    }
  }
  return result;
}

List<Money> _adjacentAmounts(
  List<String> lines,
  List<String> successWords,
  PageExtension extension,
  Set<String> allLabels,
) {
  final joined = _joinCurrencyLines(lines);
  final result = <Money>[];
  for (var index = 0; index < joined.length; index++) {
    if (!successWords.any(joined[index].contains)) continue;
    result.addAll(_firstAmountAround(joined, index, 1, extension, allLabels));
    result.addAll(_firstAmountAround(joined, index, -1, extension, allLabels));
  }
  return result;
}

List<Money> _firstAmountAround(
  List<String> lines,
  int index,
  int step,
  PageExtension extension,
  Set<String> allLabels,
) {
  for (
    var cursor = index + step;
    cursor >= 0 && cursor < lines.length;
    cursor += step
  ) {
    final line = lines[cursor];
    if (line.isEmpty || _isNoiseAmountLine(line, extension, allLabels)) {
      continue;
    }
    final amounts = _amountsInLine(line);
    if (amounts.isNotEmpty) return amounts;
    final bare = _bareAmountOfLine(line);
    if (bare != null) return [bare];
    if ((cursor - index).abs() >= 3) break;
  }
  return const [];
}

List<Money> _plainAmounts(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  final result = <Money>[];
  for (final line in lines) {
    if (_isNoiseAmountLine(line, extension, allLabels)) continue;
    if (allLabels.any((label) => _startsWithLabel(line, label, allLabels))) {
      continue;
    }
    result.addAll(_amountsInLine(line));
    final bare = _bareAmountOfLine(line);
    if (bare != null) result.add(bare);
  }
  return result;
}

bool _directionOf(List<String> lines, PageDirectionRules rules) {
  if (_anyContains(lines, rules.inflowWhenAny)) return true;
  if (_anyContains(lines, rules.outflowWhenAny)) return false;
  return rules.fixed == Direction.inflow;
}

String? _paymentMethodOf(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  for (final label in extension.account.methodLabels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label, extension, allLabels);
      if (value != null) return value;
    }
  }
  for (final line in lines) {
    for (final token in extension.account.knownTokens) {
      if (line == token ||
          line.startsWith('$token ') ||
          line.startsWith('$token(') ||
          line.startsWith('$token（')) {
        return line.startsWith('$token(') || line.startsWith('$token（')
            ? line
            : token;
      }
    }
    if (_bankCardLine.hasMatch(line)) return line;
  }
  return null;
}

({String hint, bool inferred}) _accountOf(
  String? method,
  PageExtension extension,
  String channel,
) {
  final fallback = extension.account.defaultAccount;
  final token = method?.split(RegExp(r'\s+')).first.trim();
  if (token == null || token.isEmpty) {
    return (hint: fallback, inferred: true);
  }
  if (isChannelOnlyPaymentMethod(token)) {
    return (hint: fallback, inferred: true);
  }
  if (extension.account.alipayFunding && channel == 'alipay') {
    final funding = alipayFundingAccountOf(token);
    return funding == null
        ? (hint: fallback, inferred: true)
        : (hint: funding, inferred: false);
  }
  return (hint: token, inferred: false);
}

String _counterpartyOf(
  List<String> lines,
  PageExtension extension, {
  required bool inflow,
  required Set<String> allLabels,
}) {
  final rules = extension.counterparty;
  final labels = inflow && rules.inflowLabels.isNotEmpty
      ? rules.inflowLabels
      : rules.labels;
  for (final label in labels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _valueAt(lines, index, label, extension, allLabels);
      if (value != null) return value;
    }
  }
  final fromRegex = _regexCounterpartyOf(lines, rules.regex);
  if (fromRegex != null) return fromRegex;
  if (rules.maskedLine) {
    for (final line in lines) {
      if (_looksLikeMaskedAccount(line)) return line;
    }
  }
  if (rules.merchantBeforeMethodLabel) {
    final merchant = _merchantBeforeMethodLabel(lines, extension, allLabels);
    if (merchant.isNotEmpty) return merchant;
  }
  if (rules.merchantBeforeDateTime) {
    final merchant = _merchantBeforeDateTime(lines, extension, allLabels);
    if (merchant.isNotEmpty) return merchant;
  }
  if (rules.merchantBeforeAmount) {
    final merchant = _merchantBeforeAmount(lines, extension, allLabels);
    if (merchant.isNotEmpty) return merchant;
  }
  return '';
}

/// 行正则取对方。只试 ≤64 字的行，单页累计超过 50ms 就放弃剩余匹配，
/// 避免一份导入文件拖慢整个采集 drain。
const _counterpartyRegexBudget = Duration(milliseconds: 50);
const _regexLineMaxLength = 64;
const _regexValueMaxLength = 40;

String? _regexCounterpartyOf(List<String> lines, List<String> patterns) {
  if (patterns.isEmpty) return null;
  final clock = Stopwatch()..start();
  final compiled = <RegExp>[for (final pattern in patterns) RegExp(pattern)];
  for (final pattern in compiled) {
    for (final line in lines) {
      if (clock.elapsed >= _counterpartyRegexBudget) return null;
      if (line.length > _regexLineMaxLength) continue;
      final match = pattern.firstMatch(line);
      if (match == null) continue;
      final raw = match.groupCount > 0 ? match.group(1) : match.group(0);
      final value = raw?.trim();
      if (value == null ||
          value.isEmpty ||
          value.length > _regexValueMaxLength) {
        continue;
      }
      return value;
    }
  }
  return null;
}

bool _looksLikeMaskedAccount(String line) {
  if (!RegExp(r'\*{3,}').hasMatch(line) || line.contains(RegExp(r'\s'))) {
    return false;
  }
  return line.replaceAll(RegExp(r'[\d*]'), '').isNotEmpty;
}

String _merchantBeforeMethodLabel(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  for (var index = 0; index < lines.length; index++) {
    final isMethod = extension.account.methodLabels.any(
      (label) => _startsWithLabel(lines[index], label, allLabels),
    );
    if (!isMethod) continue;
    for (var cursor = index - 1; cursor >= 0 && index - cursor <= 3; cursor--) {
      final candidate = lines[cursor].trim();
      if (candidate.isEmpty) continue;
      if (!_looksLikeMerchant(candidate, extension, allLabels)) break;
      return candidate;
    }
  }
  return '';
}

String _merchantBeforeDateTime(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  for (var index = 1; index < lines.length; index++) {
    if (!_dateTime.hasMatch(lines[index])) continue;
    final candidate = lines[index - 1].trim();
    if (!_looksLikeMerchant(candidate, extension, allLabels)) continue;
    return candidate;
  }
  return '';
}

/// 账单详情把大金额单独放一行（`-19.88`），商户名紧挨在上一行。
String _merchantBeforeAmount(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (_isNoiseAmountLine(line, extension, allLabels)) continue;
    if (_amountsInLine(line).isEmpty && _bareAmountOfLine(line) == null) {
      continue;
    }
    for (var cursor = index - 1; cursor >= 0 && index - cursor <= 3; cursor--) {
      final candidate = lines[cursor].trim();
      if (candidate.isEmpty) continue;
      if (!_looksLikeMerchant(candidate, extension, allLabels)) break;
      return candidate;
    }
  }
  return '';
}

bool _looksLikeMerchant(
  String line,
  PageExtension extension,
  Set<String> allLabels,
) {
  if (line.length < 2 || line.length > 40) return false;
  if (!RegExp(r'[A-Za-z\u4e00-\u9fa5]').hasMatch(line)) return false;
  if (line.contains('¥') || line.contains('￥')) return false;
  if (_bareAmountOfLine(line) != null) return false;
  if (_dateTime.hasMatch(line) || _monthDayTime.hasMatch(line)) return false;
  if (_anyContains([line], extension.successWords)) return false;
  if (_anyContains([line], extension.rejectWords)) return false;
  if (_safetyRejectWords.any(line.contains)) return false;
  if (extension.amount.noiseWords.any(line.contains)) return false;
  if (_uiActionWords.any(line.contains)) return false;
  if (extension.account.knownTokens.any(line.contains)) return false;
  if (_bankCardLine.hasMatch(line)) return false;
  if (allLabels.any((label) => _startsWithLabel(line, label, allLabels))) {
    return false;
  }
  return true;
}

String _descriptionOf(
  List<String> lines,
  PageExtension extension,
  Set<String> allLabels,
) {
  for (final label in extension.description.labels) {
    for (var index = 0; index < lines.length; index++) {
      final value = _descriptionValueAt(
        lines,
        index,
        label,
        extension,
        allLabels,
      );
      if (value == null) continue;
      if (value.length > 40) continue;
      if (_uiActionWords.any(value.contains)) continue;
      return value;
    }
  }
  if (extension.description.merchantFallback) {
    final merchant = _merchantBeforeMethodLabel(lines, extension, allLabels);
    if (merchant.isNotEmpty) return merchant;
  }
  return extension.description.fallback;
}

String? _descriptionValueAt(
  List<String> lines,
  int index,
  String label,
  PageExtension extension,
  Set<String> allLabels,
) {
  final line = lines[index];
  if (!_startsWithLabel(line, label, allLabels)) return null;

  final inline = _stripSeparators(line.substring(label.length));
  if (inline.isNotEmpty) return inline;

  for (var cursor = index + 1; cursor < lines.length; cursor++) {
    final next = lines[cursor].trim();
    if (next.isEmpty) continue;
    if (_anyContains([next], extension.successWords)) return null;
    if (_safetyRejectWords.any(next.contains)) return null;
    if (allLabels.any((other) => _startsWithLabel(next, other, allLabels))) {
      return null;
    }
    return next;
  }
  return null;
}

final class _TimeHit {
  const _TimeHit(this.at, {required this.created, required this.band});

  final DateTime at;

  /// 来自「创建时间 / 下单时间」：钱要到之后才动账。
  final bool created;

  /// 原文精度带来的宽度：写到秒是 0，只到分钟是一分钟，只有日期是一天。
  final Duration band;
}

_TimeHit? _explicitTimeOf(
  List<String> lines,
  PageExtension extension,
  DateTime recordedAt,
) {
  final all = _allLabelsOf(extension);
  for (final (labels, created) in [
    (extension.timeLabels, false),
    (extension.createdTimeLabels, true),
  ]) {
    for (final label in labels) {
      for (var index = 0; index < lines.length; index++) {
        final value = _valueAt(
          lines,
          index,
          label,
          extension,
          all,
          maxFollowLines: 2,
        );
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

String? _explicitOrderIdOf(List<String> lines, List<String> labels) {
  for (final label in labels) {
    for (var index = 0; index < lines.length; index++) {
      if (!lines[index].startsWith(label)) continue;
      final inline = _stripSeparators(lines[index].substring(label.length));
      final text = inline.isNotEmpty
          ? inline
          : index + 1 < lines.length
          ? lines[index + 1]
          : '';
      final match = _orderIdValue.firstMatch(text);
      if (match != null) return match.group(0);
    }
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
