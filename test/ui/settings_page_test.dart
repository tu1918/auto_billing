import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/theme_extensions.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/domain/model/home_toolbar.dart';
import 'package:flowledger/domain/model/page_shell.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/theme_extensions.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ports/local_data.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/pages/home_toolbar_settings_page.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:flowledger/ui/pages/settings_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import 'fake_device_bridge.dart';

final class _EmptyThemeRepository implements ThemeExtensionRepository {
  @override
  Future<ThemeCatalog> load() async => const ThemeCatalog();

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async => importText(text);

  @override
  Future<ThemeImport> importText(String text) async =>
      const ThemeImport(catalog: ThemeCatalog());

  @override
  Future<ThemeImport> importPack(Uint8List bytes) async =>
      const ThemeImport(catalog: ThemeCatalog());

  @override
  Future<ThemeCatalog> deleteImported(String id) async => const ThemeCatalog();

  @override
  Future<String?> exportFile(String id, String directoryPath) async => null;
}

final class _FakeLocalData implements LocalData {
  @override
  Future<String> exportLedger() async => '/tmp/ledger-export.jsonl';

  @override
  Future<void> eraseAll() async {}
}

Widget settings({
  required bool showMaintenance,
  ThemePreference theme = ThemePreference.system,
  ValueChanged<ThemePreference>? onThemeChanged,
  VoidCallback? onImport,
  VoidCallback? onReload,
  bool reloading = false,
  UiPrefsUseCase? prefs,
  LocalData? localData,
  Future<bool> Function(GlassEffectMode)? onGlassModeChanged,
  Future<bool> Function(LiquidGlassPreset)? onLiquidGlassPresetChanged,
  ValueNotifier<GlassEffectMode>? glassModeNotifier,
  ValueNotifier<LiquidGlassPreset>? liquidPresetNotifier,
  ThemeExtensionService? themePacks,
  String? themeId,
  Future<bool> Function(String? id)? onThemePackChanged,
  VoidCallback? onStartThemeEdit,
}) {
  final tuning = ValueNotifier(prefs?.glassTuning ?? GlassTuning.defaults);
  final mode =
      glassModeNotifier ??
      ValueNotifier(prefs?.glassEffectMode ?? GlassEffectMode.regular);
  final preset =
      liquidPresetNotifier ??
      ValueNotifier(prefs?.liquidGlassPreset ?? LiquidGlassPreset.standard);
  return MaterialApp(
    theme: buildLedgerTheme(),
    home: GlassEffectScope(
      notifier: mode,
      child: LiquidGlassPresetScope(
        notifier: preset,
        child: GlassTuningScope(
          notifier: tuning,
          child: SettingsPage(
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
            localData: localData,
            onGlassModeChanged: onGlassModeChanged,
            onLiquidGlassPresetChanged: onLiquidGlassPresetChanged,
            themePacks: themePacks,
            themeId: themeId,
            onThemePackChanged: onThemePackChanged,
            onStartThemeEdit: onStartThemeEdit,
          ),
        ),
      ),
    ),
  );
}

Future<void> scrollToSettingsRow(WidgetTester tester, Finder finder) async {
  final list = find.byKey(const ValueKey('settings-list'));
  for (var i = 0; i < 30; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
      await tester.pumpAndSettle();
      return;
    }
    await tester.drag(list, const Offset(0, -240));
    await tester.pumpAndSettle();
  }
  fail('设置行不在页面里：$finder');
}

void main() {
  testWidgets('应用背景有独立入口，不依赖空白处长按', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      settings(showMaintenance: false, onStartThemeEdit: () => opened++),
    );
    await tester.pumpAndSettle();

    final entry = find.byKey(const ValueKey('settings-background-entry'));
    await scrollToSettingsRow(tester, find.text('应用背景'));
    expect(entry, findsOneWidget);
    expect(find.text('应用背景'), findsOneWidget);
    await tester.tap(entry);
    await tester.pump();
    expect(opened, 1);
  });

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

  testWidgets('同意状态并入隐私政策，撤回同意图标标红', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('隐私政策'));
    expect(find.text('同意状态'), findsNothing);

    final theme = Theme.of(tester.element(find.byType(SettingsPage)));
    final icon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('settings-revoke-consent')),
        matching: find.byIcon(Icons.pause_circle_outline),
      ),
    );
    expect(icon.color, theme.colorScheme.error);
  });

  testWidgets('数据导出与清除进入独立设置页', (tester) async {
    await tester.pumpWidget(
      settings(showMaintenance: false, localData: _FakeLocalData()),
    );
    await tester.pumpAndSettle();

    await scrollToSettingsRow(tester, find.text('数据管理'));
    expect(find.text('高级'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-export-ledger')), findsNothing);
    expect(find.byKey(const ValueKey('settings-erase-data')), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('settings-data-management-entry')),
    );
    await tester.pumpAndSettle();
    expect(find.text('数据管理'), findsOneWidget);

    expect(
      find.byKey(const ValueKey('settings-export-ledger')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-erase-data')), findsOneWidget);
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

    await tester.tap(find.byKey(const ValueKey('settings-theme-choice')));
    await tester.pumpAndSettle();
    // 进入独立选择页，当前值有 checkmark。
    expect(find.text('暗夜模式'), findsOneWidget);
    await tester.tap(find.text('暗夜模式'));
    await tester.pumpAndSettle();
    expect(picked, ThemePreference.dark);
    // 选择成功后自动返回设置页，行内当前值立即刷新（规范 §16.18/19）。
    expect(find.text('暗夜模式'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-theme-choice')));
    await tester.pumpAndSettle();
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

    expect(find.byKey(const ValueKey('settings-theme-choice')), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-theme-choice')));
    await tester.pumpAndSettle();
    expect(find.text('白昼模式'), findsOneWidget);
    expect(find.text('暗夜模式'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('debug 形态显示本地数据', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: true));
    await tester.pumpAndSettle();

    expect(find.text('本地数据'), findsOneWidget);
    expect(find.text('op 记录 3 条'), findsOneWidget);
    expect(find.text('/data/ledger'), findsOneWidget);
  });

  testWidgets('单独设置入口使用药丸卡', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: false, onImport: () {}));
    await tester.pumpAndSettle();

    final card = tester.getSize(
      find.byKey(const ValueKey('settings-import-card')),
    );
    expect(card.width, greaterThan(card.height * 2));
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

  testWidgets('设置页显示主题包入口与当前主题名', (tester) async {
    final service = ThemeExtensionService(store: _EmptyThemeRepository());
    await service.load();

    await tester.pumpWidget(
      settings(showMaintenance: false, themePacks: service, themeId: null),
    );
    await tester.pumpAndSettle();

    await scrollToSettingsRow(tester, find.text('主题包'));
    expect(find.text('主题包'), findsOneWidget);
    expect(find.text('管理'), findsOneWidget);
  });

  testWidgets('外观设置合并为一张分组卡片，行内展示当前值', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(
      settings(showMaintenance: false, prefs: prefs, onStartThemeEdit: () {}),
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('settings-appearance-controls'));
    final themeChoice = find.byKey(const ValueKey('settings-theme-choice'));
    final shellChoice = find.byKey(
      const ValueKey('settings-page-shell-choice'),
    );
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: themeChoice), findsOneWidget);
    expect(find.descendant(of: card, matching: shellChoice), findsOneWidget);
    // 导航行右侧展示当前值 + chevron（规范 §6.4）。
    final themeValue = find.descendant(
      of: themeChoice,
      matching: find.text('跟随系统'),
    );
    expect(
      tester.getRect(themeValue).left,
      greaterThan(tester.getRect(find.text('主题')).right),
    );
    expect(
      find.descendant(
        of: themeChoice,
        matching: find.byIcon(Icons.chevron_right),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: shellChoice,
        matching: find.byIcon(Icons.chevron_right),
      ),
      findsOneWidget,
    );
    // 外观分组在一张卡片里，行数变多但仍是同一组紧凑行。
    expect(tester.getSize(card).height, lessThan(420));
  });

  testWidgets('导航栏可在外观分组单独选择，立即保存', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    expect(find.text('导航栏'), findsOneWidget);
    // 当前值是底部托盘。
    expect(find.text('底部托盘'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-page-shell-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('顶部页签'));
    await tester.pumpAndSettle();
    expect(prefs.pageShell, PageShell.topTabs);
    // 单选成功后自动返回，当前值立即刷新（规范 §16.18/19）。
    expect(find.text('顶部页签'), findsOneWidget);
    expect(find.text('底部托盘'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('settings-page-shell-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('底部页签'));
    await tester.pumpAndSettle();
    expect(prefs.pageShell, PageShell.ios);
  });

  testWidgets('玻璃效果默认常规，液态玻璃提供三个预设并立即保存', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    expect(find.text('托盘玻璃'), findsOneWidget);
    expect(find.textContaining('仅影响底部托盘'), findsNothing);
    expect(find.text('参数由主题包提供'), findsNothing);
    // 当前值常规 + chevron；未开启液态时没有预设行。
    expect(find.text('常规'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('液态预设'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('settings-glass-effect-choice')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('液态玻璃'));
    await tester.pumpAndSettle();
    // 液态玻璃先弹性能风险确认，未确认前保持常规。
    expect(prefs.glassEffectMode, GlassEffectMode.regular);
    expect(find.textContaining('掉帧'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('liquid-glass-confirm')));
    await tester.pumpAndSettle();
    expect(prefs.glassEffectMode, GlassEffectMode.liquid);
    // 确认后自动返回，预设行出现并显示当前值。
    expect(find.byKey(const ValueKey('liquid-preset-choice')), findsOneWidget);
    expect(find.text('标准'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.byKey(const ValueKey('liquid-preset-choice')));
    await tester.pumpAndSettle();
    expect(find.text('清透'), findsOneWidget);
    expect(find.text('标准'), findsOneWidget);
    expect(find.text('浓郁'), findsOneWidget);
    await tester.tap(find.text('浓郁'));
    await tester.pumpAndSettle();
    expect(prefs.liquidGlassPreset, LiquidGlassPreset.rich);
  });

  testWidgets('开启液态玻璃前弹风险确认，取消不改档位', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('settings-glass-effect-choice')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('液态玻璃').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('掉帧'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(prefs.glassEffectMode, GlassEffectMode.regular);
  });

  testWidgets('玻璃效果保存失败时回滚到原档位', (tester) async {
    final notifier = ValueNotifier<GlassEffectMode>(GlassEffectMode.regular);
    await tester.pumpWidget(
      settings(
        showMaintenance: false,
        prefs: UiPrefsUseCase(store: MemoryUiPrefsStore())..load(),
        onGlassModeChanged: (mode) async => false,
        glassModeNotifier: notifier,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('settings-glass-effect-choice')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('液态玻璃').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('liquid-glass-confirm')));
    await tester.pumpAndSettle();
    expect(notifier.value, GlassEffectMode.regular);
  });

  testWidgets('液态预设保存失败时回滚', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await prefs.setGlassEffectMode(GlassEffectMode.liquid);
    final preset = ValueNotifier<LiquidGlassPreset>(LiquidGlassPreset.standard);
    await tester.pumpWidget(
      settings(
        showMaintenance: false,
        prefs: prefs,
        onLiquidGlassPresetChanged: (_) async => false,
        liquidPresetNotifier: preset,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('liquid-preset-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清透').last);
    await tester.pumpAndSettle();
    expect(preset.value, LiquidGlassPreset.standard);
  });

  testWidgets('窄屏下选择页与导航行不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await prefs.setGlassEffectMode(GlassEffectMode.liquid);
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('底部托盘'), findsOneWidget);
    // 窄屏下开启液态玻璃后，预设行只显示当前值，不再展示全部选项。
    expect(find.text('底部页签'), findsNothing);
    expect(find.byKey(const ValueKey('liquid-preset-choice')), findsOneWidget);

    // 导航栏选择页在窄屏下正常展示，不溢出。
    await tester.tap(find.byKey(const ValueKey('settings-page-shell-choice')));
    await tester.pumpAndSettle();
    expect(find.text('底部托盘'), findsOneWidget);
    expect(find.text('顶部页签'), findsOneWidget);
    expect(find.text('底部页签'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('工具栏编辑页可拖拽设置显隐与顺序', (tester) async {
    tester.view.physicalSize = const Size(1600, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(settings(showMaintenance: false, prefs: prefs));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('settings-home-toolbar-entry')),
      findsOneWidget,
    );
    expect(find.byType(HomeToolbarSettingsPage), findsNothing);

    await tester.tap(find.byKey(const ValueKey('settings-home-toolbar-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(HomeToolbarSettingsPage), findsOneWidget);
    for (final label in ['通知', '主题编辑', '本月周期性收支', '批量操作']) {
      expect(find.text(label), findsOne);
    }

    Future<void> dragFromTo(Offset from, Offset to) async {
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 700));
      await gesture.moveBy(const Offset(0, 12));
      await tester.pump();
      var moved = Offset.zero;
      final delta = to - from - const Offset(0, 12);
      while (delta.distance - moved.distance > 80) {
        final step = Offset.fromDirection(
          delta.direction,
          (delta.distance - moved.distance).clamp(0.0, 20.0),
        );
        await gesture.moveBy(step);
        moved += step;
        await tester.pump();
      }
      final rest = delta - moved;
      if (rest != Offset.zero) await gesture.moveBy(rest);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> drag(Finder source, Finder target) =>
        dragFromTo(tester.getCenter(source), tester.getCenter(target));

    // 拖到「不显示」桶。
    await drag(
      find.byKey(const ValueKey('home-toolbar-drag-recurring')),
      find.byKey(const ValueKey('home-toolbar-bucket-hidden')),
    );
    expect(prefs.homeToolbar.hidden, [HomeToolbarItem.recurring]);
    expect(prefs.homeToolbar.collapsed, [
      HomeToolbarItem.notifications,
      HomeToolbarItem.themeEdit,
      HomeToolbarItem.batch,
    ]);

    // 拖到「常驻」桶，再拖另一项到已有项前完成排序。
    await drag(
      find.byKey(const ValueKey('home-toolbar-drag-batch')),
      find.byKey(const ValueKey('home-toolbar-bucket-pinned')),
    );
    expect(prefs.homeToolbar.pinned, [HomeToolbarItem.batch]);

    await dragFromTo(
      tester.getCenter(
        find.byKey(const ValueKey('home-toolbar-drag-notifications')),
      ),
      tester.getBottomRight(
            find.byKey(const ValueKey('home-toolbar-bucket-pinned')),
          ) -
          const Offset(20, 12),
    );
    expect(prefs.homeToolbar.pinned, [
      HomeToolbarItem.batch,
      HomeToolbarItem.notifications,
    ]);

    await drag(
      find.byKey(const ValueKey('home-toolbar-drag-notifications')),
      find.byKey(const ValueKey('home-toolbar-drag-batch')),
    );
    expect(prefs.homeToolbar.pinned, [
      HomeToolbarItem.notifications,
      HomeToolbarItem.batch,
    ]);
  });
}
