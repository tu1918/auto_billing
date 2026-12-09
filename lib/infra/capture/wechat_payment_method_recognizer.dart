import '../../domain/model/payment_method.dart';
import '../../domain/parser/payment_method.dart';

/// 微信支付 / 转账页的付款方式识别。
final class WechatPaymentMethodRecognizer
    implements PaymentMethodRecognizer {
  const WechatPaymentMethodRecognizer();

  static const _labels = ['付款方式', '支付方式', '收款方式', '到账账户'];

  static const _walletTokens = [
    '零钱通',
    '零钱',
    '银行卡',
    '储蓄卡',
    '信用卡',
  ];

  @override
  PaymentMethodPlatform get platform => PaymentMethodPlatform.wechat;

  @override
  bool matches(String packageName, String activity) {
    if (packageName != 'com.tencent.mm') return false;
    final lower = activity.toLowerCase();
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
      if (!_labels.contains(line)) continue;
      if (index + 1 >= lines.length) return null;
      final value = lines[index + 1].trim();
      if (value.isEmpty || _labels.contains(value)) return null;
      return value.split(RegExp(r'\s+')).first;
    }

    for (final line in lines) {
      final token = _walletTokens.where(line.contains).firstOrNull;
      if (token != null) return token;
    }
    return null;
  }
}
