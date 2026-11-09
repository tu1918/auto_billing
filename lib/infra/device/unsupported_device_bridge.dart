import '../../ports/device_bridge.dart';

/// 非 Android 环境没有系统保存面板，导出直接失败。
final class UnsupportedDeviceBridge implements DeviceBridge {
  const UnsupportedDeviceBridge();

  @override
  Future<bool> saveFile(String path) async => false;
}
