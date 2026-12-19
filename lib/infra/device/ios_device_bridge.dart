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
  Future<void> openPaymentShortcutSetup() async {
    await _channel.invokeMethod<Object?>('openPaymentShortcutSetup');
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
  Future<bool> takePendingCaptureReview() async {
    final pending = await _channel.invokeMethod<bool>(
      'takePendingCaptureReview',
    );
    return pending ?? false;
  }

  @override
  Future<CaptureOutcomeNotice?> takePendingCaptureOutcomeNotice() async {
    final raw = await _channel.invokeMapMethod<String, Object?>(
      'takePendingCaptureOutcomeNotice',
    );
    if (raw == null) return null;
    final message = raw['message'];
    if (message is! String || message.isEmpty) return null;
    final title = raw['title'];
    final atMs = raw['atMs'];
    return CaptureOutcomeNotice(
      title: title is String ? title : '',
      message: message,
      at: atMs is num
          ? DateTime.fromMillisecondsSinceEpoch(atMs.toInt())
          : DateTime.now(),
    );
  }

  @override
  Future<LocalBillFile?> pickBillFile() async {
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'pickBillFile',
    );
    return _localBillFile(raw);
  }

  @override
  Future<List<LocalBillFile>> pendingSharedBillFiles() async {
    final raw = await _channel.invokeListMethod<Object?>(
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
    await _channel.invokeMethod<Object?>('ackSharedBillFiles', {
      'ids': ids.toList(growable: false),
    });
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
