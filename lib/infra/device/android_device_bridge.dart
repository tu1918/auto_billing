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
  Future<void> openUrl(String url) async {
    await _deviceChannel.invokeMethod<Object?>('openUrl', {'url': url});
  }

  @override
  Future<void> openShortcuts() async {}

  @override
  Future<void> openPaymentShortcutSetup() async {}

  @override
  Future<String?> importScreenshot() async => null;

  @override
  Future<bool> takePendingCaptureReview() async => false;

  @override
  Future<LocalBillFile?> pickBillFile() async {
    final raw = await _captureChannel.invokeMapMethod<Object?, Object?>(
      'pickBillFile',
    );
    return _localBillFile(raw);
  }

  @override
  Future<List<LocalBillFile>> pendingSharedBillFiles() async {
    final raw = await _captureChannel.invokeListMethod<Object?>(
      'pendingSharedBillFiles',
    );
    final files = <LocalBillFile>[];
    for (final item in raw ?? const <Object?>[]) {
      final file = _localBillFile(item);
      if (file != null) files.add(file);
    }
    return files;
  }

  @override
  Future<void> ackSharedBillFiles(Set<String> ids) async {
    if (ids.isEmpty) return;
    await _captureChannel.invokeMethod<Object?>('ackSharedBillFiles', {
      'ids': ids.toList(growable: false),
    });
  }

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

  static LocalBillFile? _localBillFile(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final fileName = value['fileName'];
    final receivedAtMs = value['receivedAtMs'];
    final bytes = value['bytes'];
    if (id is! String ||
        fileName is! String ||
        receivedAtMs is! num ||
        bytes is! Uint8List ||
        id.isEmpty ||
        fileName.isEmpty ||
        bytes.isEmpty) {
      return null;
    }
    return LocalBillFile(
      id: id,
      fileName: fileName,
      receivedAt: DateTime.fromMillisecondsSinceEpoch(receivedAtMs.toInt()),
      bytes: bytes,
    );
  }
}
