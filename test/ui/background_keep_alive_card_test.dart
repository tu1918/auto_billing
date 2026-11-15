import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ui/widgets/background_keep_alive_card.dart';

import 'fake_device_bridge.dart';

Widget card(DeviceBridge bridge, {bool startExpanded = false}) => MaterialApp(
  home: Scaffold(
    body: BackgroundKeepAliveCard(bridge: bridge, startExpanded: startExpanded),
  ),
);

void main() {
  testWidgets('W-11 保活卡显示无障碍与电池优化状态', (tester) async {
    final bridge = FakeDeviceBridge(
      healthValue: const DeviceHealthStatus(
        accessibilityEnabled: true,
        batteryOptimizationIgnored: false,
      ),
    );
    await tester.pumpWidget(card(bridge, startExpanded: true));
    await tester.pumpAndSettle();

    expect(find.text('保持自动记账运行'), findsOneWidget);
    expect(find.text('无障碍服务'), findsOneWidget);
    expect(find.text('已开启'), findsOneWidget);
    expect(find.text('电池优化'), findsOneWidget);
    expect(find.text('未加入白名单'), findsOneWidget);

    await tester.tap(find.text('去设置'));
    await tester.pumpAndSettle();
    expect(bridge.openBatteryCount, 1);
  });

  testWidgets('W-12 自启动与最近任务确认后只显示已确认', (tester) async {
    final bridge = FakeDeviceBridge(
      healthValue: DeviceHealthStatus(
        accessibilityEnabled: true,
        batteryOptimizationIgnored: true,
        autoStartConfirmedAt: DateTime.utc(2026, 11, 9, 2, 30),
        recentTaskLockedConfirmedAt: DateTime.utc(2026, 11, 8, 23, 5),
      ),
    );
    await tester.pumpWidget(card(bridge, startExpanded: true));
    await tester.pumpAndSettle();

    expect(find.text('自启动 / 后台管理'), findsOneWidget);
    expect(find.text('最近任务锁定'), findsOneWidget);
    expect(find.text('已确认'), findsNWidgets(2));
    expect(find.text('我已设置'), findsNothing);
    expect(find.text('我已锁定'), findsNothing);
  });

  testWidgets('自启动与最近任务可手动确认', (tester) async {
    final bridge = FakeDeviceBridge(
      healthValue: const DeviceHealthStatus(
        accessibilityEnabled: true,
        batteryOptimizationIgnored: true,
      ),
    );
    await tester.pumpWidget(card(bridge, startExpanded: true));
    await tester.pumpAndSettle();

    expect(find.text('未确认'), findsNWidgets(2));

    await tester.tap(find.text('我已设置'));
    await tester.pumpAndSettle();
    expect(bridge.confirmAutoStartCount, 1);

    await tester.tap(find.text('我已锁定'));
    await tester.pumpAndSettle();
    expect(bridge.confirmRecentTaskCount, 1);
  });

  testWidgets('默认收起并显示未开启数量', (tester) async {
    final bridge = FakeDeviceBridge(
      healthValue: const DeviceHealthStatus(
        accessibilityEnabled: true,
        batteryOptimizationIgnored: true,
      ),
    );
    await tester.pumpWidget(card(bridge));
    await tester.pumpAndSettle();

    expect(find.text('无障碍服务'), findsNothing);
    expect(find.text('2/4 未开启'), findsOneWidget);

    await tester.tap(find.text('保持自动记账运行'));
    await tester.pumpAndSettle();

    expect(find.text('无障碍服务'), findsOneWidget);
    expect(find.text('最近任务锁定'), findsOneWidget);
  });

  testWidgets('读取失败时显示中性状态，跳转失败不崩溃', (tester) async {
    final bridge = FakeDeviceBridge(
      healthError: PlatformException(code: 'health_failed'),
      openError: PlatformException(code: 'no_settings'),
    );
    await tester.pumpWidget(card(bridge, startExpanded: true));
    await tester.pumpAndSettle();

    expect(find.text('未能读取'), findsNWidgets(2));
    expect(find.text('未确认'), findsNWidgets(2));

    await tester.tap(find.text('去开启'));
    await tester.pumpAndSettle();

    expect(bridge.openAccessibilityCount, 1);
    expect(find.text('未能读取'), findsNWidgets(2));
  });

  testWidgets('回到前台重新读取设备状态', (tester) async {
    final bridge = FakeDeviceBridge(
      healthValue: const DeviceHealthStatus(
        accessibilityEnabled: false,
        batteryOptimizationIgnored: false,
      ),
    );
    await tester.pumpWidget(card(bridge));
    await tester.pumpAndSettle();
    expect(bridge.healthCount, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(bridge.healthCount, 2);
  });

  testWidgets('窄屏下四行不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bridge = FakeDeviceBridge(
      healthValue: DeviceHealthStatus(
        accessibilityEnabled: false,
        batteryOptimizationIgnored: false,
        autoStartConfirmedAt: DateTime.utc(2026, 11, 9, 2, 30),
        recentTaskLockedConfirmedAt: DateTime.utc(2026, 11, 8, 23, 5),
      ),
    );
    await tester.pumpWidget(card(bridge, startExpanded: true));
    await tester.pumpAndSettle();

    expect(find.text('自启动 / 后台管理'), findsOneWidget);
    expect(find.text('已确认'), findsNWidgets(2));
  });
}
