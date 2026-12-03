import 'model/draft.dart';
import 'parser/alipay_payment_method.dart';

AccountType accountTypeOf(String hint) {
  if (hint.contains('小荷包')) return AccountType.savingsPouch;
  if (hint.contains('余额宝') ||
      hint.contains('零钱通') ||
      hint.contains('理财通') ||
      hint.contains('基金') ||
      hint.contains('理财') ||
      hint.contains('黄金') ||
      hint.contains('定期') ||
      hint.contains('帮你投')) {
    return AccountType.investment;
  }
  if (hint.contains('花呗')) return AccountType.huabei;
  // 京东白条、美团月付都是先消费后还款的负债，不是自己的钱。
  if (hint.contains('白条') || hint.contains('月付')) {
    return AccountType.creditCard;
  }
  if (hint.contains('京东余额')) return AccountType.jdWallet;
  if (hint.contains('美团余额')) return AccountType.meituanWallet;
  if (hint.contains('抖音余额')) return AccountType.douyinWallet;
  if (hint.contains('信用卡')) return AccountType.creditCard;
  if (hint.contains('零钱') || hint.contains('微信')) {
    return AccountType.wechatWallet;
  }
  if (hint.contains('余额') || hint.contains('支付宝')) {
    return AccountType.alipayWallet;
  }
  if (hint.contains('储蓄卡') || hint.contains('银行') || hint.contains('卡')) {
    return AccountType.bankCard;
  }
  return AccountType.other;
}

String accountIdOf(String hint) => 'acct:$hint';

/// 页面只写了支付渠道、没有写实际出资位置时，不能把它当成明确账户。
/// 明确账户（银行卡、余额、花呗等）合并时优先于这类默认占位账户。
bool isChannelOnlyPaymentMethod(String hint, {required String channel}) {
  final text = hint.trim();
  return switch (channel) {
    'alipay' => text == '支付宝' || text == '支付宝支付',
    'wechat' => text == '微信支付' || text == '微信',
    _ => false,
  };
}

/// 账单里的支付方式会带优惠后缀（如「工商银行储蓄卡(5590)&红包」），
/// 也会用「账户余额」「余额」「支付宝余额」指同一个位置。账户身份按
/// 规范化后的文本生成，避免一笔优惠造出一个新账户。
String canonicalAccountHint(String hint, {CaptureKind? source}) {
  var text = hint.trim();
  // 旧数据里组合支付可能还没被拆开：优惠段不是账户，取第一个出资段。
  final funding = alipayFundingAccountOf(text);
  if (funding != null) text = funding;

  if (text.isEmpty || text == '/') {
    return switch (source) {
      CaptureKind.csvAlipay ||
      CaptureKind.csvPouch ||
      CaptureKind.alipayNotify ||
      CaptureKind.alipayPage => '支付宝余额',
      CaptureKind.csvJd => '京东余额',
      CaptureKind.csvMeituan => '美团余额',
      CaptureKind.csvDouyin => '抖音余额',
      _ => '零钱',
    };
  }
  if (text == '账户余额' || text == '余额' || text == '支付宝余额') {
    return '支付宝余额';
  }
  if (text == '微信零钱' || text == '零钱' || text == '微信支付') return '零钱';
  // 京东/美团账单里的支付方式写的是「微信支付 / 支付宝支付」，
  // 指的就是对应的钱包，不能因此多出两个账户。
  if (text == '支付宝支付' || text == '支付宝') return '支付宝余额';
  if (text == '京东支付') return '京东余额';
  if (text == '美团支付') return '美团余额';

  for (final bank in const ['工商银行', '建设银行', '农业银行']) {
    final prefixed = '中国$bank';
    if (text.startsWith(prefixed)) {
      text = '$bank${text.substring(prefixed.length)}';
      break;
    }
  }
  return _normalizeCardSuffix(text);
}

/// 银行卡尾号的写法不统一：「工商银行借记卡（5590）」「工商银行储蓄卡 (5590)」
/// 是同一张卡。只归一化「…卡 + 括号尾号」这一种后缀，小荷包这类自定义括号名
/// 不动——它们的账户身份已经落在账本里了。
///
/// 借记卡与储蓄卡是同一类卡的两种叫法，尾号相同时按储蓄卡归一。
final _cardSuffix = RegExp(r'^(.*?)[\s\u3000]*[(（][\s\u3000]*(\d{3,4})[\s\u3000]*[)）]$');

String _normalizeCardSuffix(String text) {
  final match = _cardSuffix.firstMatch(text);
  if (match == null) return text;
  var head = match.group(1)!.replaceAll(RegExp(r'[\s\u3000]+'), '');
  if (!head.endsWith('卡')) return text;
  head = head.replaceAll('借记卡', '储蓄卡');
  return '$head(${match.group(2)})';
}
