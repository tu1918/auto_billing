import '../model/payment_method.dart';

/// 按软件族分发。调用方只需要给一组 recognizer，不需要写 if/else。
PaymentMethodObservation? recognizePaymentMethod(
  PaymentMethodEvent event, {
  required List<PaymentMethodRecognizer> recognizers,
}) {
  for (final recognizer in recognizers) {
    if (!recognizer.matches(event.packageName, event.activity)) continue;
    final observation = recognizer.recognize(event);
    if (observation != null) return observation;
  }
  return null;
}

/// 多个软件各自实现这个接口，核心流程不绑定微信或支付宝。
abstract interface class PaymentMethodRecognizer {
  PaymentMethodPlatform get platform;

  bool matches(String packageName, String activity);

  PaymentMethodObservation? recognize(PaymentMethodEvent event);
}
