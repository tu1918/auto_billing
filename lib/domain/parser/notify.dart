import '../../core/money.dart';
import '../model/draft.dart';
import '../model/time_window.dart';
import 'alipay_balance_recharge.dart';
import 'alipay_payment_method.dart';
import 'csv_result.dart';

const notifyParserVersion = 8;

/// 通知里的写法比账单随意：全角￥、人民币/RMB，以及「支出47.40元」这类
/// 动词直接带金额。有货币标记时只认货币金额，没有时才退回裸数字。
final _currencyAmount = RegExp(
  r'(?:¥|人民币|RMB|CNY)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)'
  r'|([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:元|块|圆)',
  caseSensitive: false,
);
final _semanticAmount = RegExp(
  r'(?:金额|消费|支付|支出|收入|转入|转出|扣款|付款|收款|入账|提现|退款|转账|续费)'
  r'[^0-9¥]{0,8}¥?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
);
final _payMethod = RegExp(
  r'(?:支付方式|付款方式|支付账户|扣款方式|收款方式)\s*[:：]?\s*([^\s,，。;；]+)',
);

/// 对方字段。长标签放前面，避免「收款方全称」只吃掉「全称」；
/// 「收款方式」「付款方式」是支付方式标签，不是对方。
final _peer = RegExp(
  r'(?:收款方全称|付款方全称|商户全称|商户名称|交易对方|对方名称|'
  r'收款方(?!式|全称)|付款方(?!式|全称)|收款人|付款人|对方|'
  r'商户(?!单号|全称|名称))'
  r'\s*[:：]?\s*([^\s:：,，。;；]+)',
);

/// 待支付、失败、验证码都不是已经发生的流水。
const _ignoreWords = [
  '待支付',
  '未支付',
  '还未支付',
  '支付失败',
  '付款失败',
  '扣款失败',
  '转账失败',
  '交易关闭',
  '自动取消',
  '验证码',
  '登录提醒',
  '配置更新',
];

const _refundWords = ['退款', '退回', '返还'];

/// 券、红包、积分提醒也会带金额（「20元红包今晚失效」「3元券即将过期」），
/// 但没有收付款动作；不能因为标题像支付入口就记成一笔流水。
const _promotionWords = ['红包', '券', '立减金', '卡包', '积分'];

const _inflowWords = [
  '收款到账',
  '收款成功',
  '已收款',
  '收到转账',
  '收到一笔',
  '到账',
  '入账',
  '转入',
  '收入',
  '收款',
];

/// 会员自动续费只在「已续费 / 续费成功」时算已发生；单独的「续费提醒」
/// 「即将续费」「续费失败」不是流水。
const _renewalDoneWords = ['已续费', '续费成功', '自动续费成功'];
const _renewalReminderWords = ['即将续费', '待续费', '续费失败', '续费提醒'];

/// 开通自动续费只是订阅关系成立，不是一次扣款；聊天卡片可能顺带写月费。
/// 真机样本见 `docs/samples/wechat-renewal-notify.md`。
const _renewalSignupWords = ['已开通一项自动续费', '开通自动续费服务', '开通了一项自动续费'];

/// 不写裸「支付」：微信支付、支付宝的标题里一直有这两个字。
const _outflowWords = [
  '支出',
  '付款',
  '已支付',
  '支付成功',
  '成功支付',
  '支付了',
  '消费',
  '扣款',
  '转出',
  '提现',
  '转给',
  '买单',
  '代扣',
  '续费',
];

/// 通知标题本身就是支付通知的固定入口，正文可以不写方向。
const _wechatTitles = ['微信支付', '微信收款'];
const _alipayTitles = ['交易提醒', '小荷包资金变动提醒', '支付宝'];

String _normalize(String text) => text
    .replaceAll('\u00a0', ' ')
    .replaceAll('￥', '¥')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 有货币符号或「元」时只认货币金额，裸数字只在完全没有货币标记时才看，
/// 否则「领取12个积分」会抢在「47.40元」前面。
String? _amountText(String text) {
  final currency = _currencyAmount.firstMatch(text);
  if (currency != null) return currency.group(1) ?? currency.group(2);
  return _semanticAmount.firstMatch(text)?.group(1);
}

String _titleOf(String text) => text.split(' ').first;

/// 标题必须整体是已知入口，或入口名后面带分隔的空格；
/// 「支付宝卡包」这类营销频道不是支付通知。
bool _titleIsPayment(CaptureKind kind, String title) {
  final words = kind == CaptureKind.wechatNotify
      ? _wechatTitles
      : _alipayTitles;
  return words.any((word) => title == word || title.startsWith('$word '));
}

/// 续费通知的标题常常就是服务号 / 商户名（腾讯视频、网易云音乐），
/// 但「微信支付」「支付宝」这类通道标题不能当对方。
const _genericNotifyTitles = [
  '微信支付',
  '微信收款',
  '微信收款助手',
  '微信团队',
  '微信',
  '支付宝',
  '交易提醒',
  '小荷包资金变动提醒',
  '服务通知',
  '服务消息',
  '续费提醒',
  '续费通知',
  '自动续费',
  '扣费提醒',
];

String? _cleanServiceName(String? raw) {
  if (raw == null) return null;
  final name = raw
      .replaceFirst(RegExp(r'^(您的|你的|您|你)'), '')
      .replaceAll(RegExp(r'^[【\[（(]|[】\]）)]$'), '')
      .trim();
  if (name.length < 2) return null;
  if (_genericNotifyTitles.any(name.contains)) return null;
  return name;
}

/// 对方优先取通知标题；标题是通用通道名时，回退到正文里
/// 「腾讯视频会员已续费」这类服务名。
String? _renewalCounterparty(String text) {
  final title = _cleanServiceName(_titleOf(text));
  if (title != null) return title;
  final service = RegExp(
    r'([^\s，,。;；:：]{2,24}?)(?:会员)?(?:已续费|续费成功|自动续费成功|自动续费)',
  ).firstMatch(text)?.group(1);
  return _cleanServiceName(service);
}

CsvParseResult parseNotify(
  CaptureKind kind,
  String payload, {
  required DateTime recordedAt,
}) {
  if (kind != CaptureKind.wechatNotify && kind != CaptureKind.alipayNotify) {
    return CsvParseResult(
      issues: [
        ParseIssue(rowIndex: 0, field: '来源', message: '不支持的来源 ${kind.name}'),
      ],
    );
  }

  final text = _normalize(payload);
  final renewalDone = _renewalDoneWords.any(text.contains);
  for (final word in _ignoreWords) {
    if (text.contains(word)) {
      return CsvParseResult(
        issues: [
          ParseIssue(rowIndex: 0, field: '通知', message: '不是支付通知：出现「$word」'),
        ],
      );
    }
  }
  // 通知标题可能就叫「续费提醒」，正文却写「已续费 ￥15.0」；明确写出
  // 已发生的续费动作时不按提醒处理。
  if (!renewalDone) {
    for (final word in _renewalReminderWords) {
      if (text.contains(word)) {
        return CsvParseResult(
          issues: [
            ParseIssue(rowIndex: 0, field: '通知', message: '不是支付通知：出现「$word」'),
          ],
        );
      }
    }
    for (final word in _renewalSignupWords) {
      if (text.contains(word)) {
        return const CsvParseResult(
          issues: [
            ParseIssue(rowIndex: 0, field: '通知', message: '不是扣款通知：开通自动续费'),
          ],
        );
      }
    }
  }

  final amountText = _amountText(text);
  final amount = amountText == null ? null : Money.tryParse(amountText);

  if (amount == null) {
    return CsvParseResult(
      issues: [
        ParseIssue(rowIndex: 0, field: '金额', message: '未识别的通知文本「$text」'),
      ],
    );
  }

  final actionText = text.replaceAll(_peer, ' ').replaceAll(_payMethod, ' ');
  final isRefund = _refundWords.any(actionText.contains);
  final balanceRecharge =
      kind == CaptureKind.alipayNotify && isAlipayBalanceRecharge(actionText);
  final isInflow = balanceRecharge || _inflowWords.any(actionText.contains);
  final isOutflow = _outflowWords.any(actionText.contains);
  final titleSaysPayment = _titleIsPayment(kind, _titleOf(text));
  final isPromotion = _promotionWords.any(actionText.contains);

  // 营销提醒即使标题像支付入口，只要没有收付款动作就不算一笔流水。
  if (!isRefund &&
      !isInflow &&
      !isOutflow &&
      (isPromotion || !titleSaysPayment)) {
    return CsvParseResult(
      issues: [
        ParseIssue(
          rowIndex: 0,
          field: '收/支',
          message: isPromotion ? '不是支付通知：营销提醒「$text」' : '未识别的通知文本「$text」',
        ),
      ],
    );
  }

  final direction = isRefund || (isInflow && !isOutflow)
      ? Direction.inflow
      : Direction.outflow;

  final method = _payMethod.firstMatch(text)?.group(1);
  final peer = _peer.firstMatch(text)?.group(1);
  final renewalPeer =
      direction == Direction.outflow && text.contains('续费')
      ? _renewalCounterparty(text)
      : null;
  final fallback = kind == CaptureKind.wechatNotify ? '微信零钱' : '支付宝余额';
  // 充值的付款方式只是出资来源，入账目标是支付宝余额。
  final funding = method == null
      ? null
      : kind == CaptureKind.alipayNotify
      ? alipayFundingAccountOf(method)
      : method;
  final accountHint = balanceRecharge ? fallback : (funding ?? fallback);
  final accountInferred = !balanceRecharge && funding == null;
  // 余额充值通知通常不写对方：入账目标是支付宝余额，付款卡就是转移的另一端。
  // 补上之后派生层才能补镜像腿并成组，而不是留一条落单的资金转移。
  final counterparty = peer ??
      (balanceRecharge ? (method ?? '') : (renewalPeer ?? ''));

  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint: accountHint,
        occurredAt: recordedAt,
        amountCents: amount.abs().cents,
        direction: direction,
        counterparty: counterparty,
        description: kind == CaptureKind.wechatNotify ? '微信支付通知' : '支付宝通知',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: balanceRecharge ? FlowHint.transfer : FlowHint.none,
        rowIndex: 0,
        // 通知不带交易时间，只有到达时刻：钱已经在到达前扣掉，区间单边。
        timeExplicit: false,
        timeWindow: TimeWindow(recordedAt.subtract(arrivalLag), recordedAt),
        counterpartyExplicit: peer != null,
        accountInferred: accountInferred,
        layer: PaymentLayer.payment,
        channel: kind == CaptureKind.wechatNotify ? 'wechat' : 'alipay',
      ),
    ],
  );
}
