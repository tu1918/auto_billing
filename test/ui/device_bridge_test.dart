import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/device/unsupported_device_bridge.dart';

import '../fixtures/test_images.dart';
import 'fake_device_bridge.dart';

void main() {
  test('假设备端口返回注入的背景图字节', () async {
    final device = FakeDeviceBridge()..pickedBackgroundImage = onePixelPng;
    expect(await device.pickBackgroundImage(), onePixelPng);
    expect(device.pickBackgroundImageCount, 1);
  });

  test('不支持的平台返回 null', () async {
    expect(await const UnsupportedDeviceBridge().pickBackgroundImage(), isNull);
  });
}
