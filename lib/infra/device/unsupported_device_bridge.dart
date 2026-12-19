import 'dart:typed_data';

import '../../ports/device_bridge.dart';

/// 非 Android 环境没有系统保存面板与保活设置，全部按默认值处理。
final class UnsupportedDeviceBridge implements DeviceBridge {
  const UnsupportedDeviceBridge();

  @override
  Future<bool> saveFile(String path) async => false;

  @override
  Future<bool> shareFile(String path) async => false;

  @override
  Future<String?> pickJsonFile() async => null;

  @override
  Future<Uint8List?> pickThemePack() async => null;

  @override
  Future<Uint8List?> pickBackgroundImage() async => null;

  @override
  Future<void> restartApp() async {}

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<void> openShortcuts() async {}

  @override
  Future<void> openPaymentShortcutSetup() async {}

  @override
  Future<String?> importScreenshot() async => null;

  @override
  Future<bool> takePendingCaptureReview() async => false;

  @override
  Future<CaptureOutcomeNotice?> takePendingCaptureOutcomeNotice() async =>
      null;

  @override
  Future<LocalBillFile?> pickBillFile() async => null;

  @override
  Future<List<LocalBillFile>> pendingSharedBillFiles() async => const [];

  @override
  Future<void> ackSharedBillFiles(Set<String> ids) async {}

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
