import 'package:flutter/services.dart';

import '../../ports/device_bridge.dart';

/// Android 侧的系统能力都走 `flowledger/capture` 通道。
final class AndroidDeviceBridge implements DeviceBridge {
  AndroidDeviceBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  final MethodChannel _channel;

  @override
  Future<bool> saveFile(String path) async {
    final saved = await _channel.invokeMethod<bool>('saveFile', {'path': path});
    return saved ?? false;
  }
}
