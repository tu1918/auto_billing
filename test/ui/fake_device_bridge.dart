import 'dart:typed_data';

import 'package:flowledger/ports/device_bridge.dart';

/// 可注入健康状态与计数的设备端口替身，供界面测试共用。
final class FakeDeviceBridge implements DeviceBridge {
  FakeDeviceBridge({
    this.healthValue = const DeviceHealthStatus(),
    this.healthError,
    this.openError,
    this.confirmError,
    this.pendingCaptureReview = false,
  });

  DeviceHealthStatus healthValue;
  Object? healthError;
  Object? openError;
  Object? confirmError;
  bool pendingCaptureReview;

  String? savedPath;
  String? sharedPath;
  String? pickedJson;
  Uint8List? pickedThemePack;
  Uint8List? pickedBackgroundImage;
  LocalBillFile? pickedBillFile;
  List<LocalBillFile> sharedBillFiles = [];
  final Set<String> ackedSharedBillIds = {};
  int pickBackgroundImageCount = 0;
  int pickBillFileCount = 0;
  int healthCount = 0;
  int restartCount = 0;
  int openAppSettingsCount = 0;
  int openShortcutsCount = 0;
  int openPaymentShortcutSetupCount = 0;
  int importScreenshotCount = 0;
  int takePendingCaptureReviewCount = 0;
  String? importScreenshotMessage;
  int openAccessibilityCount = 0;
  int openBatteryCount = 0;
  int requestBatteryCount = 0;
  int openAutoStartCount = 0;
  int confirmAutoStartCount = 0;
  int confirmRecentTaskCount = 0;

  @override
  Future<bool> saveFile(String path) async {
    savedPath = path;
    return true;
  }

  @override
  Future<bool> shareFile(String path) async {
    sharedPath = path;
    return true;
  }

  @override
  Future<String?> pickJsonFile() async => pickedJson;

  @override
  Future<Uint8List?> pickThemePack() async => pickedThemePack;

  @override
  Future<Uint8List?> pickBackgroundImage() async {
    pickBackgroundImageCount++;
    return pickedBackgroundImage;
  }

  @override
  Future<void> restartApp() async {
    restartCount++;
  }

  @override
  Future<void> openAppSettings() async {
    openAppSettingsCount++;
  }

  @override
  Future<void> openShortcuts() async {
    openShortcutsCount++;
  }

  @override
  Future<void> openPaymentShortcutSetup() async {
    openPaymentShortcutSetupCount++;
  }

  @override
  Future<String?> importScreenshot() async {
    importScreenshotCount++;
    return importScreenshotMessage;
  }

  @override
  Future<bool> takePendingCaptureReview() async {
    takePendingCaptureReviewCount++;
    final value = pendingCaptureReview;
    pendingCaptureReview = false;
    return value;
  }

  CaptureOutcomeNotice? pendingCaptureOutcomeNotice;
  int takePendingCaptureOutcomeNoticeCount = 0;

  @override
  Future<CaptureOutcomeNotice?> takePendingCaptureOutcomeNotice() async {
    takePendingCaptureOutcomeNoticeCount++;
    final value = pendingCaptureOutcomeNotice;
    pendingCaptureOutcomeNotice = null;
    return value;
  }

  @override
  Future<LocalBillFile?> pickBillFile() async {
    pickBillFileCount++;
    return pickedBillFile;
  }

  @override
  Future<List<LocalBillFile>> pendingSharedBillFiles() async => sharedBillFiles;

  @override
  Future<void> ackSharedBillFiles(Set<String> ids) async {
    ackedSharedBillIds.addAll(ids);
    sharedBillFiles = [
      for (final file in sharedBillFiles)
        if (!ids.contains(file.id)) file,
    ];
  }

  @override
  Future<DeviceHealthStatus> health() async {
    healthCount++;
    if (healthError != null) throw healthError!;
    return healthValue;
  }

  @override
  Future<void> openAccessibilitySettings() async {
    openAccessibilityCount++;
    if (openError != null) throw openError!;
  }

  @override
  Future<void> openBatteryOptimizationSettings() async {
    openBatteryCount++;
    if (openError != null) throw openError!;
  }

  @override
  Future<void> requestBatteryOptimizationExemption() async {
    requestBatteryCount++;
    if (openError != null) throw openError!;
    healthValue = DeviceHealthStatus(
      accessibilityEnabled: healthValue.accessibilityEnabled,
      batteryOptimizationIgnored: true,
      autoStartConfirmedAt: healthValue.autoStartConfirmedAt,
      recentTaskLockedConfirmedAt: healthValue.recentTaskLockedConfirmedAt,
    );
  }

  @override
  Future<void> openAutoStartSettings() async {
    openAutoStartCount++;
    if (openError != null) throw openError!;
  }

  @override
  Future<void> confirmAutoStart() async {
    confirmAutoStartCount++;
    if (confirmError != null) throw confirmError!;
  }

  @override
  Future<void> confirmRecentTaskLocked() async {
    confirmRecentTaskCount++;
    if (confirmError != null) throw confirmError!;
  }
}
