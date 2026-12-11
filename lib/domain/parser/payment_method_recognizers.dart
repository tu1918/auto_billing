import '../model/payment_method.dart';
import 'payment_method.dart';

/// 内置的软件识别顺序。核心层按包名与 Activity 分发，新增软件只加一项。
const defaultPaymentMethodRecognizers = [
  WechatPaymentMethodRecognizer(),
  AlipayPaymentMethodRecognizer(),
];

/// 页面所属的付款方式平台。收银台可能挂在淘宝、闲鱼等包名里，
/// 不能只看 `page_rules` 的渠道标识。
PaymentMethodPlatform? paymentPlatformOfPage(
  String packageName,
  String activity,
) {
  for (final recognizer in defaultPaymentMethodRecognizers) {
    if (recognizer.matches(packageName, activity)) return recognizer.platform;
  }
  return null;
}

/// 支付宝 / 淘宝系收银台的付款方式识别。
final class AlipayPaymentMethodRecognizer implements PaymentMethodRecognizer {
  const AlipayPaymentMethodRecognizer();

  static const _packages = {
    'com.eg.android.AlipayGphone',
    'com.taobao.taobao',
    'com.taobao.idlefish',
  };

  static const _walletTokens = ['支付宝余额', '账户余额', '余额宝', '花呗', '支付宝小荷包'];

  static const _labels = ['付款方式', '支付方式', '扣款方式', '付款账户', '支付账户'];

  static const _noisePrefixes = [
    '优先使用此方式',
    '更改付款方式',
    '支付金额',
    '有国家贴息',
    '淘宝平台商户',
  ];

  @override
  PaymentMethodPlatform get platform => PaymentMethodPlatform.alipay;

  @override
  bool matches(String packageName, String activity) {
    if (!_packages.contains(packageName)) return false;
    final lower = activity.toLowerCase();
    if (lower.isEmpty || lower == 'android.app.dialog') return true;
    return lower.contains('com.alipay.') ||
        lower.contains('mspcontaineractivity');
  }

  @override
  PaymentMethodObservation? recognize(PaymentMethodEvent event) {
    final lines = _cleanLines(event.lines);
    if (lines.isEmpty) return null;

    final method = _methodOf(lines);
    if (method == null || method.isEmpty) return null;
    return PaymentMethodObservation(
      platform: platform,
      method: method,
      occurredAt: event.occurredAt,
      packageName: event.packageName,
      activity: event.activity,
    );
  }

  String? _methodOf(List<String> lines) {
    // 收银台整页读取先看「付款方式」标签后面的值：页面上可能同时有
    // 花呗分期、红包等推广文字，不能让它们盖过用户当前选择的方式。
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final label = _labels
          .where((candidate) => line.startsWith(candidate))
          .firstOrNull;
      if (label == null) continue;
      final inline = line
          .substring(label.length)
          .replaceFirst(RegExp(r'^[\s:：·•]+'), '')
          .trim();
      if (inline.isNotEmpty) {
        final method = _fromValue(inline);
        if (method != null) return method;
      }
      if (index + 1 < lines.length) {
        final method = _fromValue(lines[index + 1]);
        if (method != null) return method;
      }
    }

    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (_noisePrefixes.any(line.startsWith)) continue;
      final wallet = _walletTokens.where(line.contains).firstOrNull;
      if (wallet != null) return wallet;

      final compact = _compact(line);
      if (_looksLikeCardOrBank(compact)) {
        if (index + 1 < lines.length) {
          final next = _compact(lines[index + 1]);
          if (_looksLikeCardOnly(next) && !_looksLikeCardOnly(compact)) {
            return '$compact$next';
          }
        }
        return compact;
      }

      if (index + 1 < lines.length) {
        final next = _compact(lines[index + 1]);
        if (_looksLikeCardOnly(compact) && _looksLikeBank(next)) {
          return '$next$compact';
        }
      }
    }
    return null;
  }

  /// 标签后面的值可能写成「招商银行信用卡(8388)」「零钱通」，
  /// 也可能只是一个渠道名；认不出来时让调用方继续找下一处。
  String? _fromValue(String value) {
    final text = value.trim();
    if (text.isEmpty) return null;
    final wallet = _walletTokens.where(text.contains).firstOrNull;
    if (wallet != null) return wallet;
    final compact = _compact(text);
    if (_looksLikeCardOrBank(compact)) return compact;
    return null;
  }

  List<String> _cleanLines(List<String> lines) => [
    for (final line in lines)
      if (line.trim().isNotEmpty) line.trim(),
  ];

  String _compact(String text) => text.replaceAll(RegExp(r'\s+'), '');

  bool _looksLikeCardOrBank(String text) =>
      _looksLikeBank(text) || _looksLikeCardOnly(text);

  bool _looksLikeBank(String text) => const [
    '工商银行',
    '建设银行',
    '中国银行',
    '农业银行',
    '交通银行',
    '邮储银行',
    '浦发银行',
    '中信银行',
    '光大银行',
    '民生银行',
    '华夏银行',
    '平安银行',
    '兴业银行',
    '广发银行',
    '招商银行',
  ].any(text.contains);

  bool _looksLikeCardOnly(String text) =>
      text.contains('储蓄卡') || text.contains('信用卡') || text.contains('银行卡');
}

/// 微信支付 / 转账页的付款方式识别。
final class WechatPaymentMethodRecognizer implements PaymentMethodRecognizer {
  const WechatPaymentMethodRecognizer();

  static const _labels = ['付款方式', '支付方式', '收款方式', '到账账户'];

  static const _walletTokens = ['零钱通', '零钱', '银行卡', '储蓄卡', '信用卡'];

  @override
  PaymentMethodPlatform get platform => PaymentMethodPlatform.wechat;

  @override
  bool matches(String packageName, String activity) {
    if (packageName != 'com.tencent.mm') return false;
    final lower = activity.toLowerCase();
    if (lower.isEmpty || lower == 'android.app.dialog') return true;
    return lower.contains('.remittance.') ||
        lower.contains('uipagefragmentactivity') ||
        lower.contains('.wallet.') ||
        lower.contains('.wxpay.');
  }

  @override
  PaymentMethodObservation? recognize(PaymentMethodEvent event) {
    final lines = [
      for (final line in event.lines)
        if (line.trim().isNotEmpty) line.trim(),
    ];
    if (lines.isEmpty) return null;

    final method = _methodOf(lines);
    if (method == null || method.isEmpty) return null;
    return PaymentMethodObservation(
      platform: platform,
      method: method,
      occurredAt: event.occurredAt,
      packageName: event.packageName,
      activity: event.activity,
    );
  }

  String? _methodOf(List<String> lines) {
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final label = _labels
          .where((candidate) => line.startsWith(candidate))
          .firstOrNull;
      if (label == null) continue;
      final inline = line
          .substring(label.length)
          .replaceFirst(RegExp(r'^[\s:：·•]+'), '')
          .trim();
      if (inline.isNotEmpty) return _firstToken(inline);
      if (index + 1 >= lines.length) continue;
      final value = lines[index + 1].trim();
      if (value.isEmpty || _labels.contains(value)) continue;
      return _firstToken(value);
    }

    for (final line in lines) {
      final token = _walletTokens.where(line.contains).firstOrNull;
      if (token != null) return token;
    }
    return null;
  }

  String _firstToken(String value) => value.split(RegExp(r'\s+')).first;
}
