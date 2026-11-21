import 'package:flutter/services.dart';

import '../../ports/capture_signals.dart';
import 'android_capture_signals.dart';

/// App Intent 写完队列后由原生侧发来 `{'queue': ...}`，Dart 只负责唤醒 drain。
final class IosCaptureSignals implements CaptureSignals {
  IosCaptureSignals({EventChannel? channel})
    : _channel = channel ?? captureEventsChannel;

  final EventChannel _channel;

  @override
  Stream<String> get pending => _channel.receiveBroadcastStream().map(_queueOf);

  String _queueOf(Object? event) {
    if (event is Map) {
      final queue = event['queue'];
      if (queue is String) return queue;
    }
    return '';
  }
}
