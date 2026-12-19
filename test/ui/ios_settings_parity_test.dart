import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ui/pages/settings_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import 'fake_device_bridge.dart';

void main() {
  testWidgets('iOS 可开启识别后自动打开应用', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: SettingsPage(
          opCount: 0,
          dataDirectory: '/data/ledger',
          device: FakeDeviceBridge(),
          uiPrefs: prefs,
          showMaintenance: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('识别后自动打开应用'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    expect(prefs.autoOpenCaptureReview, isFalse);
    await tester.tap(
      find.byKey(const ValueKey('settings-auto-open-capture-review-switch')),
    );
    await tester.pumpAndSettle();
    expect(prefs.autoOpenCaptureReview, isTrue);
  });

  testWidgets('iOS 设置有一键配置支付截图快捷指令的入口', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final device = FakeDeviceBridge();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: SettingsPage(
          opCount: 0,
          dataDirectory: '/data/ledger',
          device: device,
          uiPrefs: prefs,
          showMaintenance: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('支付截图快捷指令'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('获取当前 App → 截屏 → 寄己记识别'), findsOneWidget);
    final button = find.byKey(
      const ValueKey('settings-ios-shortcut-setup-button'),
    );
    expect(button, findsOneWidget);

    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(device.openPaymentShortcutSetupCount, 1);
  });

  testWidgets('iOS 设置显示采集入口且不出现 Android 保活项', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: SettingsPage(
          opCount: 0,
          dataDirectory: '/data/ledger',
          device: FakeDeviceBridge(),
          uiPrefs: prefs,
          showMaintenance: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('iOS 自动化进阶'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('iOS 自动化进阶'), findsOneWidget);
    expect(find.text('自动记账采集'), findsNothing);
    expect(find.text('无障碍识别管理'), findsNothing);
    expect(find.text('保持自动记账运行'), findsNothing);

    final automationCard = find.byKey(
      const ValueKey('settings-advanced-automation'),
    );
    expect(automationCard, findsOneWidget);
    expect(
      find.descendant(of: automationCard, matching: find.text('iOS 自动化进阶')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: automationCard, matching: find.text('启用资金追踪')),
      findsOneWidget,
    );
    expect(find.text('开启后记录资金位置和余额'), findsNothing);

    await tester.tap(find.text('iOS 自动化进阶'));
    await tester.pumpAndSettle();
    expect(find.text('iOS 进阶设置 · 1/3'), findsOneWidget);
  });
}
