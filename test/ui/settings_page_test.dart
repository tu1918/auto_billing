import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/pages/settings_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import 'fake_device_bridge.dart';

Widget settings({
  required bool showMaintenance,
  ThemePreference theme = ThemePreference.system,
  ValueChanged<ThemePreference>? onThemeChanged,
  VoidCallback? onImport,
  VoidCallback? onReload,
  bool reloading = false,
  UiPrefsUseCase? prefs,
}) => MaterialApp(
  theme: buildLedgerTheme(),
  home: SettingsPage(
    opCount: 3,
    dataDirectory: '/data/ledger',
    device: FakeDeviceBridge(),
    themePreference: theme,
    onThemeChanged: onThemeChanged,
    onImport: onImport,
    onReload: onReload,
    reloading: reloading,
    showMaintenance: showMaintenance,
    uiPrefs: prefs,
  ),
);

void main() {
  testWidgets('未同意隐私政策时不展示未开启的采集权限', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore(consented: false));
    await prefs.load();
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    expect(find.text('新流水提醒'), findsNothing);
    expect(find.text('保持自动记账运行'), findsNothing);
    expect(find.text('按应用设置默认账户'), findsNothing);
  });

  testWidgets('release 形态不显示维护与诊断区块', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: false));
    await tester.pumpAndSettle();

    expect(find.text('自动记账'), findsOneWidget);
    expect(find.text('高级'), findsNothing);
    expect(find.text('本地数据'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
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

  testWidgets('设置页排版角色统一：分组标题 labelMedium、卡片标题 titleSmall', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: false));
    await tester.pumpAndSettle();

    final theme = Theme.of(tester.element(find.text('外观')));
    expect(tester.widget<Text>(find.text('外观')).style, theme.settingsSection);
    expect(tester.widget<Text>(find.text('主题')).style, theme.settingsCardTitle);
  });

  testWidgets('release 形态提供账单导入入口，不提供重新处理', (tester) async {
    var imported = false;
    await tester.pumpWidget(
      settings(showMaintenance: false, onImport: () => imported = true),
    );
    await tester.pumpAndSettle();

    expect(find.text('账单导入'), findsOneWidget);
    expect(find.text('重新处理流水'), findsNothing);

    await tester.tap(find.text('账单导入'));
    expect(imported, isTrue);
  });

  testWidgets('debug 形态可以重新处理流水', (tester) async {
    var reloaded = false;
    await tester.pumpWidget(
      settings(showMaintenance: true, onReload: () => reloaded = true),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('重新处理流水'));
    await tester.tap(find.text('重新处理流水'));
    expect(reloaded, isTrue);
  });
}
