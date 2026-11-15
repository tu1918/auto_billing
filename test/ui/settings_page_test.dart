import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/pages/settings_page.dart';

import 'fake_device_bridge.dart';

Widget settings({
  required bool showMaintenance,
  ThemePreference theme = ThemePreference.system,
  ValueChanged<ThemePreference>? onThemeChanged,
}) => MaterialApp(
  home: SettingsPage(
    opCount: 3,
    dataDirectory: '/data/ledger',
    device: FakeDeviceBridge(),
    themePreference: theme,
    onThemeChanged: onThemeChanged,
    showMaintenance: showMaintenance,
  ),
);

void main() {
  testWidgets('release 形态不显示维护与诊断区块', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: false));
    await tester.pumpAndSettle();

    expect(find.text('自动记账'), findsOneWidget);
    expect(find.text('高级'), findsNothing);
    expect(find.text('本地数据'), findsNothing);
    expect(find.text('账本、采集原文与日志只存在本机。'), findsOneWidget);
  });

  testWidgets('主题可以切到白昼与暗夜', (tester) async {
    ThemePreference? picked;
    await tester.pumpWidget(
      settings(
        showMaintenance: false,
        onThemeChanged: (value) => picked = value,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('外观'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);

    await tester.tap(find.text('暗夜模式'));
    await tester.pumpAndSettle();
    expect(picked, ThemePreference.dark);
    expect(
      tester
          .widget<SegmentedButton<ThemePreference>>(
            find.byType(SegmentedButton<ThemePreference>),
          )
          .selected,
      {ThemePreference.dark},
    );

    await tester.tap(find.text('白昼模式'));
    await tester.pumpAndSettle();
    expect(picked, ThemePreference.light);
  });

  testWidgets('窄屏下主题选项不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(settings(showMaintenance: false));
    await tester.pumpAndSettle();

    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('白昼模式'), findsOneWidget);
    expect(find.text('暗夜模式'), findsOneWidget);
  });

  testWidgets('debug 形态显示本地数据', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: true));
    await tester.pumpAndSettle();

    expect(find.text('本地数据'), findsOneWidget);
    expect(find.text('op 记录 3 条'), findsOneWidget);
    expect(find.text('/data/ledger'), findsOneWidget);
  });
}
