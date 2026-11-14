import 'package:flutter/services.dart';

import '../../ports/txn_notifier.dart';

/// Android 侧的通知：权限、渠道与发送都走平台通道。
final class AndroidTxnNotifier implements TxnNotifier {
  AndroidTxnNotifier({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/notify');

  final MethodChannel _channel;

  @override
  Future<NotifyState> status() async {
    final raw = await _channel.invokeMapMethod<String, Object?>('status');
    if (raw == null || raw['supported'] != true) return NotifyState.unsupported;
    return raw['granted'] == true ? NotifyState.granted : NotifyState.denied;
  }

  @override
  Future<bool> requestPermission() async {
    final granted = await _channel.invokeMethod<bool>('requestPermission');
    return granted ?? false;
  }

  @override
  Future<void> openSettings() async {
    await _channel.invokeMethod<Object?>('openSettings');
  }

  @override
  Future<bool> notifyNewTxns(int count) async {
    if (count <= 0) return false;
    final posted = await _channel.invokeMethod<bool>('notify', {
      'count': count,
    });
    return posted ?? false;
  }

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async {
    final posted = await _channel.invokeMethod<bool>('notifyTransfer', {
      'title': title,
      'body': body,
    });
    return posted ?? false;
  }
}
