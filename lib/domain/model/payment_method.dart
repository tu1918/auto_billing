/// 付款方式所属的软件族。核心层只认识平台，不认识具体包名。
enum PaymentMethodPlatform { wechat, alipay }

/// 付款方式识别事件的输入。只保留无障碍事件里的文本，不带像素。
final class PaymentMethodEvent {
  const PaymentMethodEvent({
    required this.packageName,
    required this.activity,
    required this.lines,
    required this.occurredAt,
  });

  final String packageName;
  final String activity;
  final List<String> lines;
  final DateTime occurredAt;
}

/// 一次成功的付款方式观察。它只是证据，不直接生成流水。
final class PaymentMethodObservation {
  const PaymentMethodObservation({
    required this.platform,
    required this.method,
    required this.occurredAt,
    required this.packageName,
    required this.activity,
  });

  final PaymentMethodPlatform platform;
  final String method;
  final DateTime occurredAt;
  final String packageName;
  final String activity;
}
