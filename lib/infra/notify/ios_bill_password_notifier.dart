import 'package:flutter/services.dart';

import '../../ports/bill_password_notifier.dart';

/// iOS 的解压码结果通知，与流水通知共用原生通知中心。
final class IosBillPasswordNotifier implements BillPasswordNotifier {
  const IosBillPasswordNotifier({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/ios_notification');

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
