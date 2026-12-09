import '../../core/money.dart';
import '../model/draft.dart';
import '../model/page_text.dart';
import '../model/time_window.dart';
import '../model/wechat_transfer.dart';
import 'page_rules.dart';

export '../model/wechat_transfer.dart';

const _remittanceActivity = '.remittance.';

/// 微信转账页面不显示转账单号；身份来自转账时间 + 金额 + 账户 + 对方。
final class WechatTransferObservation {
  const WechatTransferObservation({
    required this.kind,
    required this.direction,
    required this.occurredAt,
    required this.counterparty,
    this.amountCents,
    this.accountHint,
    this.accountInferred = false,
    this.timeInferred = false,
    this.receivedAt,
  });

  final WechatTransferEventKind kind;
  final WechatTransferDirection direction;
  final DateTime occurredAt;
  final String counterparty;
  final int? amountCents;
  final String? accountHint;

  /// 账户来自裸「零钱」行，而不是「付款方式」标签。
  final bool accountInferred;

  /// 支付成功页没有转账时间，先用观察时刻占位。
  final bool timeInferred;

  /// 对方收款页写明的实际收款时间；转账匹配仍使用 [occurredAt]。
  final DateTime? receivedAt;
}

sealed class WechatTransferPageResult {
  const WechatTransferPageResult();
}

final class NotWechatTransfer extends WechatTransferPageResult {
  const NotWechatTransfer();
}

final class WechatTransferSkip extends WechatTransferPageResult {
  const WechatTransferSkip();
}

final class WechatTransferObserve extends WechatTransferPageResult {
  const WechatTransferObserve(this.observation);

  final WechatTransferObservation observation;
}

/// 「你已收款，资金已存入零钱」：钱已经到零钱，直接生成一笔收入。
/// 这个页面不进状态机——转入没有待确认、退还、过期这些状态。
final class WechatTransferIncome extends WechatTransferPageResult {
  const WechatTransferIncome(this.draft);

  final TxnDraft draft;
}

/// 微信转账页读不出账本需要的字段（例如金额），照样记一条解析问题。
final class WechatTransferIssue extends WechatTransferPageResult {
  const WechatTransferIssue(this.field, this.message);

  final String field;
  final String message;
}

/// 设备端 OCR 的常见误字。只在这里归一化一次，状态词按归一化后的文本判断。
String normalizeWechatOcr(String text) => text
    .replaceAll('\u00a0', ' ')
    // 交易详情页的常见误字：商戶 / 储蓋卡。
    .replaceAll('商戶', '商户')
    .replaceAll('商户金称', '商户全称')
    .replaceAll('全祢', '全称')
    .replaceAll('支付时闻', '支付时间')
    .replaceAll('付款时闻', '付款时间')
    .replaceAll('支付万式', '支付方式')
    .replaceAll('付款万式', '付款方式')
    .replaceAll('储蓋卡', '储蓄卡')
    .replaceAll('储盖卡', '储蓄卡')
    .replaceAll('储著卡', '储蓄卡')
    .replaceAll('儲蓄卡', '储蓄卡')
    .replaceAll('銀行', '银行')
    .replaceAll('脹', '务')
    .replaceAll('你己收款', '你已收款')
    .replaceAll('己收款', '已收款')
    .replaceAll('己退还', '已退还')
    .replaceAll('己退回', '已退回')
    .replaceAll('己过期', '已过期')
    .replaceAll('己退款', '已退款')
    .replaceAll('己存入零钱', '已存入零钱')
    .replaceAll('资全', '资金')
    .replaceAll('資', '资')
    .replaceAll('餘', '余');

const _expiredWords = ['已过期'];
const _refundedWords = ['已退还', '已退回'];
const _confirmedWords = ['已收款'];

/// 「胡子怡已收款」是对方收下了我的转账；「你已收款」是对方转入，必须排除。
final _peerConfirmed = RegExp(r'([^\s，,。<>＞〉|]+?)已收款');
const _waitingWords = ['待你收款', '待收款', '未收款'];
const _incomingConfirmedWords = ['已收款', '收款时间', '已存入零钱'];

const _timeLabelWords = ['转账时间', '创建时间'];
const _outgoingWords = ['转账给', '将退还给你', '对方未收款'];

/// 待对方收款页会写「待 XX 收款」或「待 XX 确认收款」，XX 是对方昵称。
final _awaiting = RegExp(r'待\s*([^\s，,。<>＞〉|]+?)\s*(?:确认)?收款');

/// 退还页写「已退款到零钱 / 已退还至 …」，这是退款到账账户。
final _refundTo = RegExp(r'(?:已退款到|已退还至|退款到|退还至)\s*([^\s，,。<>＞〉|]+)');
const _wechatResultHost = 'UIPageFragmentActivity';

/// 详情页入口只在单笔详情出现；状态词漏读时用它兜底成 skip，而不是发起页。
const _terminalPageWords = ['账单详情', '交易详情', '转账详情'];

final _dateTime = RegExp(
  r'(\d{4})\s*[-/年.]\s*(\d{1,2})\s*[-/月.]\s*(\d{1,2})\s*日?'
  r'(?:\s*(\d{1,2})[:时点](\d{2})(?::(\d{2}))?)?',
);

final _counterpartyPattern = RegExp(r'转账给\s*[:：]?\s*([^\s，,。<>＞〉|]+)');

final _bareAmountLine = RegExp(r'^[+]?[¥￥]?\s*([0-9][0-9,]*\.[0-9]{1,2})$');

const _accountLabels = ['付款方式', '支付方式', '到账账户', '退还至'];
final _accountWord = RegExp(r'零钱通|零钱|银行|储蓄卡|信用卡');
final _accountBankLine = RegExp(
  r'^[^\s]+(?:储蓄卡|信用卡|银行卡)(?:\([^)]*\)|（[^）]*）)?$',
);

bool _containsAny(String text, List<String> words) => words.any(text.contains);

String? _valueAfterLabel(List<String> lines, String label) {
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (!line.startsWith(label)) continue;
    final inline = line
        .substring(label.length)
        .replaceFirst(RegExp(r'^[\s:：·•]+'), '')
        .trim();
    if (inline.isNotEmpty) return inline;
    for (var next = index + 1; next < lines.length; next++) {
      final value = lines[next].trim();
      if (value.isEmpty) continue;
      return value;
    }
    return null;
  }
  return null;
}

({String? hint, bool inferred}) _accountOf(List<String> lines) {
  for (final label in _accountLabels) {
    final value = _valueAfterLabel(lines, label);
    if (value == null || value.isEmpty) continue;
    return (hint: value.split(RegExp(r'\s+')).first.trim(), inferred: false);
  }

  final refundTo = _refundTo.firstMatch(lines.join(' '));
  if (refundTo != null) {
    var value = refundTo.group(1)!.trim();
    if (value.startsWith('零钱通')) value = '零钱通';
    if (value.startsWith('零钱')) value = '零钱';
    return (hint: value, inferred: true);
  }

  final candidates = <String>[
    for (final line in lines)
      if (!line.contains('余额') &&
          (_accountWord.hasMatch(line) || _accountBankLine.hasMatch(line)))
        line,
  ];
  if (candidates.length == 1) {
    return (hint: candidates.single.trim(), inferred: true);
  }
  return (hint: null, inferred: false);
}

DateTime? _transferTimeOf(List<String> lines) {
  for (final line in lines) {
    for (final label in _timeLabelWords) {
      if (!line.contains(label)) continue;
      final match = _dateTime.firstMatch(line);
      if (match != null) return _dateOf(match);
    }
  }
  // 标签没带值（OCR 常把值排到标签上面）：收款时间 / 退款时间都在转账时间之后，
  // 早的那条才是转账时间，也是和发起页对齐的键。
  final all = _dateTimesOf(lines)..sort();
  return all.isEmpty ? null : all.first;
}

/// 页面上出现的所有日期时间，按行序。
List<DateTime> _dateTimesOf(List<String> lines) => [
  for (final line in lines)
    for (final match in _dateTime.allMatches(line)) _dateOf(match),
];

/// 收款页同时写转账时间和收款时间：转账在前、收款在后，流水时间用收款时间
/// （钱进零钱的时刻）。只读到一条就用那一条。
DateTime? _receivedAtOf(List<String> lines) {
  final all = _dateTimesOf(lines)..sort();
  return all.isEmpty ? null : all.last;
}

/// 收款页写的是「零钱余额 / 零钱通余额」，不是付款方式；读不到方式时按零钱记。
String _inflowAccountOf(List<String> lines) {
  for (final label in const ['收款方式', '到账账户']) {
    final value = _valueAfterLabel(lines, label);
    if (value != null && value.isNotEmpty) {
      return value.split(RegExp(r'\s+')).first.trim();
    }
  }
  final toChange = lines.any(
    (line) =>
        line == '零钱通' || line.startsWith('零钱通 ') || line.startsWith('零钱通余额'),
  );
  return toChange ? '零钱通' : '零钱';
}

DateTime _dateOf(RegExpMatch match) => DateTime(
  int.parse(match.group(1)!),
  int.parse(match.group(2)!),
  int.parse(match.group(3)!),
  int.parse(match.group(4) ?? '0'),
  int.parse(match.group(5) ?? '0'),
  int.parse(match.group(6) ?? '0'),
);

int? _amountOf(List<String> lines) {
  final amounts = <int>{};
  for (final line in lines) {
    final match = _bareAmountLine.firstMatch(line.replaceAll(' ', ''));
    if (match == null) continue;
    final amount = Money.tryParse(match.group(1)!);
    if (amount != null && amount.cents > 0) amounts.add(amount.cents);
  }
  return amounts.length == 1 ? amounts.single : null;
}

WechatTransferObservation _observation({
  required WechatTransferEventKind kind,
  required DateTime occurredAt,
  required String counterparty,
  int? amountCents,
  String? accountHint,
  bool accountInferred = false,
  bool timeInferred = false,
  DateTime? receivedAt,
}) => WechatTransferObservation(
  kind: kind,
  direction: WechatTransferDirection.outgoing,
  occurredAt: occurredAt,
  counterparty: counterparty,
  amountCents: amountCents,
  accountHint: accountHint,
  accountInferred: accountInferred,
  timeInferred: timeInferred,
  receivedAt: receivedAt,
);

WechatTransferPageResult _incomeOf(
  PaymentPageText page,
  List<String> lines, {
  required DateTime recordedAt,
}) {
  final amountCents = _amountOf(lines);
  if (amountCents == null) return const WechatTransferIssue('金额', '未识别到金额');
  final receivedAt = _receivedAtOf(lines);
  return WechatTransferIncome(
    TxnDraft(
      accountHint: _inflowAccountOf(lines),
      occurredAt: receivedAt ?? recordedAt,
      amountCents: amountCents,
      direction: Direction.inflow,
      counterparty: '',
      description: '微信转账',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
      timeExplicit: receivedAt != null,
      timeWindow: receivedAt != null
          ? TimeWindow.point(receivedAt)
          : TimeWindow(recordedAt.subtract(captureLag), recordedAt),
      counterpartyExplicit: false,
      layer: PaymentLayer.payment,
      channel: 'wechat',
      visitId: page.visitId,
      enrichmentOnly: page.enrichment,
    ),
  );
}

WechatTransferPageResult parseWechatTransferPage(
  PaymentPageText page, {
  required DateTime recordedAt,
}) {
  final pageKind = page.pageKind;
  final isRemittance = page.activity.contains(_remittanceActivity);
  final isResultHost = page.activity.contains(_wechatResultHost);
  // 适配层可能把转账详情页也判成 result；`.remittance.` 的页面始终按转账
  // 页处理，否则收款页会被当成支付成功页拒掉，历史 raw 也就没法重放。
  final isTransferDetail =
      pageKind == PageKind.transferDetail ||
      (isRemittance && pageKind != PageKind.history);
  final isResultPage =
      pageKind == PageKind.result || (pageKind == null && isResultHost);
  if (pageSourceOf(page.packageName)?.channel != 'wechat' ||
      (!isTransferDetail && !isResultPage)) {
    return const NotWechatTransfer();
  }

  final lines = [
    for (final line in page.lines)
      if (normalizeWechatOcr(line).trim().isNotEmpty)
        normalizeWechatOcr(line).trim(),
  ];
  final text = lines.join('\n');

  // 支付成功页（UIPageFragmentActivity）是转账发起成功的唯一即时证据：
  // 页面没有转账时间，先用观察时刻进入待确认桶，详情页到达后再校正。
  if (isResultPage && !isTransferDetail) {
    final awaiting = _awaiting.firstMatch(text);
    if (awaiting == null) return const NotWechatTransfer();
    final recipient = awaiting.group(1)!.trim();
    // 「待你收款」是对方转入、钱还没进来；只有写对方名字才是发起转出。
    if (recipient == '你') return const WechatTransferSkip();
    return WechatTransferObserve(
      _observation(
        kind: WechatTransferEventKind.initiated,
        occurredAt: recordedAt,
        counterparty: recipient,
        amountCents: _amountOf(lines),
        timeInferred: true,
      ),
    );
  }

  final awaiting = _awaiting.firstMatch(text);
  final awaitingMe = awaiting?.group(1)?.trim() == '你';
  // 待对方收款页即使 OCR 漏掉「转账给」，写对方昵称的「待 XX 收款」仍是转出。
  final wanted = awaiting != null && !awaitingMe;
  if (awaitingMe) return const WechatTransferSkip();

  // 「胡子怡已收款」写的是对方昵称，是对方收下了我的转账；
  // 「你已收款」写的是自己，是对方转入，走下面的 incoming 分支。
  final peerConfirmedMatch = _peerConfirmed.firstMatch(text);
  final peerConfirmed =
      peerConfirmedMatch != null && peerConfirmedMatch.group(1)!.trim() != '你';

  final hasOutgoing =
      wanted || peerConfirmed || _containsAny(text, _outgoingWords);
  if (!hasOutgoing) {
    final incoming =
        _containsAny(text, _expiredWords) ||
        _containsAny(text, _refundedWords) ||
        _containsAny(text, _incomingConfirmedWords) ||
        _containsAny(text, _waitingWords);
    if (!incoming) return const NotWechatTransfer();
    if (_containsAny(text, _expiredWords) ||
        _containsAny(text, _refundedWords) ||
        _containsAny(text, _waitingWords)) {
      return const WechatTransferSkip();
    }
    return _incomeOf(page, lines, recordedAt: recordedAt);
  }

  final expired = _containsAny(text, _expiredWords);
  final refunded = _containsAny(text, _refundedWords);
  final confirmed = _containsAny(text, _confirmedWords) || peerConfirmed;
  final initiated = wanted;

  if (!expired &&
      !refunded &&
      !confirmed &&
      !initiated &&
      _containsAny(text, _waitingWords)) {
    return const WechatTransferSkip();
  }

  final counterparty =
      _counterpartyPattern.firstMatch(text)?.group(1)?.trim() ??
      awaiting?.group(1)?.trim() ??
      '对方';
  final amountCents = _amountOf(lines);
  final account = _accountOf(lines);
  final transferTime = _transferTimeOf(lines);
  final receivedAt = _receivedAtOf(lines);

  WechatTransferEventKind? kind;
  if (expired) {
    kind = WechatTransferEventKind.expired;
  } else if (refunded) {
    kind = WechatTransferEventKind.refunded;
  } else if (confirmed) {
    kind = WechatTransferEventKind.confirmed;
  } else if (initiated) {
    kind = WechatTransferEventKind.initiated;
  }

  if (kind != null) {
    // 终态与发起页都必须读到转账时间：匹配键精确到秒，不拿采集时刻冒充。
    if (transferTime == null) return const WechatTransferSkip();
    return WechatTransferObserve(
      _observation(
        kind: kind,
        occurredAt: transferTime,
        counterparty: counterparty,
        amountCents: amountCents,
        accountHint: account.hint,
        accountInferred: account.inferred,
        receivedAt: kind == WechatTransferEventKind.confirmed
            ? receivedAt
            : null,
      ),
    );
  }

  if (transferTime != null) {
    // 没有命中任何状态词、却已经是账单详情页：不能凭「有转账时间」就
    // 当成发起页，否则漏读的「已退还 / 已过期」会变成新的待确认支出。
    if (_terminalPageWords.any(text.contains)) {
      return const WechatTransferSkip();
    }
    return WechatTransferObserve(
      _observation(
        kind: WechatTransferEventKind.initiated,
        occurredAt: transferTime,
        counterparty: counterparty,
        amountCents: amountCents,
        accountHint: account.hint,
        accountInferred: account.inferred,
      ),
    );
  }

  return WechatTransferObserve(
    _observation(
      kind: WechatTransferEventKind.intent,
      occurredAt: recordedAt,
      counterparty: counterparty,
      amountCents: amountCents,
      accountHint: account.hint,
    ),
  );
}
