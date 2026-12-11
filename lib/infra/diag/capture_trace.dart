import 'package:flutter/services.dart';

import '../../ports/capture_trace.dart';

/// 把支付识别链路的关键节点同时写到 Android logcat，真机联调时直接
/// `adb logcat -s FlowLedger` 就能看到识别到的账户与应用结果。
/// 桌面与 iOS 没有这个通道，失败时静默忽略，诊断文件仍照常写入。
final class ChannelCaptureTrace implements CaptureTrace {
  ChannelCaptureTrace({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  final MethodChannel _channel;

  @override
  Future<void> log(String event, Map<String, Object?> fields) async {
    try {
      await _channel.invokeMethod<void>('logCapture', {
        'event': event,
        'fields': fields,
      });
    } catch (_) {}
  }
}
