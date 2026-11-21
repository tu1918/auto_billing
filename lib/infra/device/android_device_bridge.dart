import 'package:flutter/services.dart';

import '../../ports/device_bridge.dart';

/// Android 侧的系统能力：导出走 `flowledger/capture`，保活走 `flowledger/device`。
final class AndroidDeviceBridge implements DeviceBridge {
  AndroidDeviceBridge({
    MethodChannel? captureChannel,
    MethodChannel? deviceChannel,
  }) : _captureChannel =
           captureChannel ?? const MethodChannel('flowledger/capture'),
       _deviceChannel =
           deviceChannel ?? const MethodChannel('flowledger/device');

  final MethodChannel _captureChannel;
  final MethodChannel _deviceChannel;

  @override
  Future<bool> saveFile(String path) async {
    final saved = await _captureChannel.invokeMethod<bool>('saveFile', {
      'path': path,
    });
    return saved ?? false;
  }

  @override
  Future<bool> shareFile(String path) async {
    final shared = await _captureChannel.invokeMethod<bool>('shareFile', {
      'path': path,
    });
    return shared ?? false;
  }

  @override
  Future<String?> pickJsonFile() =>
      _captureChannel.invokeMethod<String>('pickFile');

  @override
  Future<Uint8List?> pickThemePack() =>
      _captureChannel.invokeMethod<Uint8List>('pickThemePack');

  @override
  Future<Uint8List?> pickBackgroundImage() =>
      _captureChannel.invokeMethod<Uint8List>('pickBackgroundImage');

  @override
  Future<void> restartApp() async {
    await _deviceChannel.invokeMethod<Object?>('restartApp');
  }

  @override
  Future<void> openAppSettings() async {
    await _deviceChannel.invokeMethod<Object?>('openAppSettings');
  }

  @override
  Future<void> openShortcuts() async {}

  @override
  Future<String?> importScreenshot() async => null;

  @override
  Future<DeviceHealthStatus> health() async {
    final raw = await _deviceChannel.invokeMapMethod<String, Object?>('health');
    if (raw == null) return const DeviceHealthStatus();
    return DeviceHealthStatus(
      accessibilityEnabled: raw['accessibilityEnabled'] == true,
      batteryOptimizationIgnored: raw['batteryOptimizationIgnored'] == true,
      autoStartConfirmedAt: _parseTime(raw['autoStartConfirmedAt']),
      recentTaskLockedConfirmedAt: _parseTime(
        raw['recentTaskLockedConfirmedAt'],
      ),
    );
  }

  @override
  Future<void> openAccessibilitySettings() =>
      _invoke('openAccessibilitySettings');

  @override
  Future<void> openBatteryOptimizationSettings() =>
      _invoke('openBatteryOptimizationSettings');

  @override
  Future<void> requestBatteryOptimizationExemption() =>
      _invoke('requestBatteryOptimizationExemption');

  @override
  Future<void> openAutoStartSettings() => _invoke('openAutoStartSettings');

  @override
  Future<void> confirmAutoStart() => _invoke('confirmAutoStart');

  @override
  Future<void> confirmRecentTaskLocked() => _invoke('confirmRecentTaskLocked');

  Future<void> _invoke(String method) async {
    await _deviceChannel.invokeMethod<Object?>(method);
  }

  /// 系统给的是 ISO 字符串；坏数据当没确认过，不抛异常。
  static DateTime? _parseTime(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}
