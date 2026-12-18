import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/device/ios_device_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flowledger/ios_device');
  final calls = <MethodCall>[];
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    calls.clear();
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'saveFile' || 'shareFile' => true,
        'pickFile' => '{"version":1}',
        'pickThemePack' ||
        'pickBackgroundImage' => Uint8List.fromList([1, 2, 3]),
        _ => null,
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('文件面板与系统设置跳转走 iOS device 通道', () async {
    final bridge = IosDeviceBridge();

    expect(await bridge.saveFile('/tmp/diagnostics.json'), isTrue);
    expect(await bridge.shareFile('/tmp/diagnostics.json'), isTrue);
    expect(await bridge.pickJsonFile(), '{"version":1}');
    expect(await bridge.pickThemePack(), Uint8List.fromList([1, 2, 3]));
    expect(await bridge.pickBackgroundImage(), Uint8List.fromList([1, 2, 3]));
    await bridge.openAppSettings();
    await bridge.openShortcuts();
    await bridge.openPaymentShortcutSetup();

    expect(calls.map((call) => call.method), [
      'saveFile',
      'shareFile',
      'pickFile',
      'pickThemePack',
      'pickBackgroundImage',
      'openAppSettings',
      'openShortcuts',
      'openPaymentShortcutSetup',
    ]);
    expect(calls[0].arguments, {'path': '/tmp/diagnostics.json'});
    expect(calls[1].arguments, {'path': '/tmp/diagnostics.json'});
  });

  test('health 与保活动作在 iOS 上按不支持处理', () async {
    final bridge = IosDeviceBridge();

    final health = await bridge.health();
    await bridge.openAccessibilitySettings();
    await bridge.openBatteryOptimizationSettings();
    await bridge.requestBatteryOptimizationExemption();
    await bridge.openAutoStartSettings();
    await bridge.confirmAutoStart();
    await bridge.confirmRecentTaskLocked();

    expect(health.accessibilityEnabled, isFalse);
    expect(health.batteryOptimizationIgnored, isFalse);
    expect(calls, isEmpty);
  });

  test('相册导入截图返回原生识别结果', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'importScreenshot'
          ? {'accepted': true, 'message': '已记录 1 笔，待确认'}
          : null;
    });

    final message = await IosDeviceBridge().importScreenshot();

    expect(calls.single.method, 'importScreenshot');
    expect(message, '已记录 1 笔，待确认');
  });
}
