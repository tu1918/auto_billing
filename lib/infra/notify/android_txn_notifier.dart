import 'dart:async';

import 'package:flutter/services.dart';

import '../../ports/txn_notifier.dart';

/// Android 侧的通知：权限、渠道与发送都走平台通道。
/// 通知点开时原生侧推回 `openTxn`，冷启动则通过 `pendingTxn` 主动取。
final class AndroidTxnNotifier implements TxnNotifier {
  AndroidTxnNotifier({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('flowledger/notify') {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'openTxn') return null;
      final txnId = call.arguments;
      if (txnId is String && txnId.isNotEmpty) _openTxns.add(txnId);
      return null;
    });
  }

  final MethodChannel _channel;
  final _openTxns = StreamController<String>.broadcast();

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
  Future<bool> notifyNewTxns(int count, {String? txnId}) async {
    if (count <= 0) return false;
    final posted = await _channel.invokeMethod<bool>('notify', {
      'count': count,
      'txnId': txnId,
    });
    return posted ?? false;
  }

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async {
    if (count <= 0) return false;
    final posted = await _channel.invokeMethod<bool>('notifyAccountConfirm', {
      'count': count,
      'txnId': txnId,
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

  @override
  Future<bool> notifyCaptureMissed() async {
    final posted = await _channel.invokeMethod<bool>('notifyCaptureMissed');
    return posted ?? false;
  }

  @override
  Stream<String> get openTxnRequests => _openTxns.stream;

  @override
  Future<String?> takePendingTxnId() =>
      _channel.invokeMethod<String>('pendingTxn');
}
