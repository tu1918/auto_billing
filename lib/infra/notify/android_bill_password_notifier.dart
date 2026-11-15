import 'package:flutter/services.dart';

import '../../ports/bill_password_notifier.dart';

/// Android 侧的解压码结果通知；具体渠道与样式由原生 `TxnNotifications` 负责。
final class AndroidBillPasswordNotifier implements BillPasswordNotifier {
  const AndroidBillPasswordNotifier({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/notify');

  final MethodChannel _channel;

  @override
  Future<bool> notify({required String title, required String body}) async {
    final posted = await _channel.invokeMethod<bool>('notifyBillPassword', {
      'title': title,
      'body': body,
    });
    return posted ?? false;
  }
}
