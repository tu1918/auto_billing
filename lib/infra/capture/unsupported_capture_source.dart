import '../../ports/capture_source.dart';

/// 非 Android 环境（测试、未来 iOS）不采集，只返回一个明确的状态。
final class UnsupportedCaptureSource implements CaptureSource {
  const UnsupportedCaptureSource();

  @override
  Future<CaptureStatus> status() async => const CaptureStatus();

  @override
  Future<List<CapturedEvent>> drain() async => const [];

  @override
  Future<void> ack() async {}

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<void> requestSmsPermission() async {}

  @override
  Future<bool> saveFile(String path) async => false;
}
