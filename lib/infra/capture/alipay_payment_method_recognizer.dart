import '../../domain/model/payment_method.dart';
import '../../domain/parser/payment_method.dart';

/// 支付宝 / 淘宝系收银台的付款方式识别。
final class AlipayPaymentMethodRecognizer
    implements PaymentMethodRecognizer {
  const AlipayPaymentMethodRecognizer();

  static const _packages = {
    'com.eg.android.AlipayGphone',
    'com.taobao.taobao',
    'com.taobao.idlefish',
  };

  static const _walletTokens = [
    '支付宝余额',
    '账户余额',
    '余额宝',
    '花呗',
    '支付宝小荷包',
  ];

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
    return lower.contains('com.alipay.') ||
        lower.contains('mspcontaineractivity');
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
      if (_noisePrefixes.any(line.startsWith)) continue;
      if (_walletTokens.any(line.contains)) {
        return _walletTokens.firstWhere(line.contains);
      }

      final compact = line.replaceAll(RegExp(r'\s+'), '');
      if (_looksLikeCardOrBank(compact)) {
        if (index + 1 < lines.length) {
          final next = lines[index + 1].replaceAll(RegExp(r'\s+'), '');
          if (_looksLikeCardOnly(next)) return '$compact$next';
        }
        return compact;
      }

      if (index + 1 < lines.length) {
        final next = lines[index + 1].replaceAll(RegExp(r'\s+'), '');
        if (_looksLikeCardOnly(compact) && _looksLikeBank(next)) {
          return '$next$compact';
        }
      }
    }
    return null;
  }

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
      text.contains('储蓄卡') ||
      text.contains('信用卡') ||
      text.contains('银行卡');
}
