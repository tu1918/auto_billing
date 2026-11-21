import 'package:flutter/services.dart';

import '../../ports/device_bridge.dart';

/// iOS 系统面板与设置入口。保活、无障碍等 Android 能力在 iOS 上没有对应项。
final class IosDeviceBridge implements DeviceBridge {
  IosDeviceBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/ios_device');

  final MethodChannel _channel;

  @override
  Future<bool> saveFile(String path) async {
    final saved = await _channel.invokeMethod<bool>('saveFile', {'path': path});
    return saved ?? false;
  }

  @override
  Future<bool> shareFile(String path) async {
    final shared = await _channel.invokeMethod<bool>('shareFile', {
      'path': path,
    });
    return shared ?? false;
  }

  @override
  Future<String?> pickJsonFile() => _channel.invokeMethod<String>('pickFile');

  @override
  Future<Uint8List?> pickThemePack() =>
      _channel.invokeMethod<Uint8List>('pickThemePack');

  @override
  Future<Uint8List?> pickBackgroundImage() =>
      _channel.invokeMethod<Uint8List>('pickBackgroundImage');

  @override
  Future<void> restartApp() async {}

  @override
  Future<void> openAppSettings() async {
    await _channel.invokeMethod<Object?>('openAppSettings');
  }

  @override
  Future<void> openShortcuts() async {
    await _channel.invokeMethod<Object?>('openShortcuts');
  }

  @override
  Future<String?> importScreenshot() async {
    final raw = await _channel.invokeMapMethod<String, Object?>(
      'importScreenshot',
    );
    final message = raw?['message'];
    return message is String ? message : null;
  }

  @override
  Future<DeviceHealthStatus> health() async => const DeviceHealthStatus();

  @override
  Future<void> openAccessibilitySettings() async {}

  @override
  Future<void> openBatteryOptimizationSettings() async {}

  @override
  Future<void> requestBatteryOptimizationExemption() async {}

  @override
  Future<void> openAutoStartSettings() async {}

  @override
  Future<void> confirmAutoStart() async {}

  @override
  Future<void> confirmRecentTaskLocked() async {}
}
