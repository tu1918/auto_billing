import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/device/android_device_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const captureChannel = MethodChannel('flowledger/capture');
  const deviceChannel = MethodChannel('flowledger/device');
  final captureCalls = <MethodCall>[];
  final deviceCalls = <MethodCall>[];
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    captureCalls.clear();
    deviceCalls.clear();
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(captureChannel, (call) async {
      captureCalls.add(call);
      return call.method == 'saveFile';
    });
    messenger.setMockMethodCallHandler(deviceChannel, (call) async {
      deviceCalls.add(call);
      return switch (call.method) {
        'health' => {
          'accessibilityEnabled': true,
          'batteryOptimizationIgnored': false,
          'autoStartConfirmedAt': '2026-11-09T10:30:00.000+08:00',
          'recentTaskLockedConfirmedAt': '不是时间',
        },
        'openAccessibilitySettings' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(captureChannel, null);
    messenger.setMockMethodCallHandler(deviceChannel, null);
  });

  test('导出走 capture 通道，保活方法走 device 通道', () async {
    final bridge = AndroidDeviceBridge();

    expect(await bridge.saveFile('/tmp/diagnostics.json'), isTrue);
    await bridge.openAutoStartSettings();
    await bridge.confirmRecentTaskLocked();

    expect(captureCalls.single.method, 'saveFile');
    expect(captureCalls.single.arguments, {'path': '/tmp/diagnostics.json'});
    expect(deviceCalls.map((call) => call.method), [
      'openAutoStartSettings',
      'confirmRecentTaskLocked',
    ]);
  });

  test('health 解析 ISO 时间，坏数据与缺字段都当未确认', () async {
    final bridge = AndroidDeviceBridge();

    final health = await bridge.health();
    expect(health.accessibilityEnabled, isTrue);
    expect(health.batteryOptimizationIgnored, isFalse);
    expect(health.autoStartConfirmedAt, DateTime.utc(2026, 11, 9, 2, 30));
    expect(health.recentTaskLockedConfirmedAt, isNull);
  });

  test('health 没有返回映射时给默认状态', () async {
    messenger.setMockMethodCallHandler(deviceChannel, (call) async => null);

    final health = await AndroidDeviceBridge().health();

    expect(health.accessibilityEnabled, isFalse);
    expect(health.batteryOptimizationIgnored, isFalse);
    expect(health.autoStartConfirmedAt, isNull);
    expect(health.recentTaskLockedConfirmedAt, isNull);
  });
}
