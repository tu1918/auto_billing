import 'dart:async';

import 'package:flutter/services.dart';

import '../../ports/capture_signals.dart';

const EventChannel captureEventsChannel = EventChannel(
  'flowledger/capture_events',
);

/// 对应 Kotlin 的 `CaptureEventsChannel`：每个事件的载荷是 `{'queue': ...}`。
final class AndroidCaptureSignals implements CaptureSignals {
  AndroidCaptureSignals({EventChannel? channel})
    : _channel = channel ?? captureEventsChannel;

  final EventChannel _channel;

  @override
  Stream<String> get pending =>
      _channel.receiveBroadcastStream().map(_queueOf);

  String _queueOf(Object? event) {
    if (event is Map) {
      final queue = event['queue'];
      if (queue is String) return queue;
    }
    return '';
  }
}
