import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/fab_settings.dart';
import 'package:flowledger/domain/model/page_shell.dart';
import 'package:flowledger/domain/model/privacy.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ports/ui_prefs.dart';

void main() {
  test('通知类型与主题落盘后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadNotificationTypes(), TxnNotifyType.values.toSet());
    expect(await store.loadTheme(), ThemePreference.system);
    expect(await store.loadAutoRecognizePasswords(), isTrue);
    expect(await store.loadBillArchiveRecoveryVersion(), 0);

    await store.saveNotificationTypes({TxnNotifyType.newTxn});
    await store.saveTheme(ThemePreference.dark);
    await store.saveAutoRecognizePasswords(false);
    await store.saveBillArchiveRecoveryVersion(1);
    await store.saveGlassEffectMode(GlassEffectMode.liquid);
    await store.saveLiquidGlassPreset(LiquidGlassPreset.rich);
    const tuning = GlassTuning(
      offTransparency: 0.15,
      blurStrength: 0.2,
      blurTransparency: 0.4,
      liquidStrength: 0.8,
      liquidTransparency: 0.9,
    );
    await store.saveGlassTuning(tuning);

    final reopened = FileUiPrefsStore(directory: directory);
    expect(await reopened.loadNotificationTypes(), {TxnNotifyType.newTxn});
    expect(await reopened.loadTheme(), ThemePreference.dark);
    expect(await reopened.loadAutoRecognizePasswords(), isFalse);
    expect(await reopened.loadBillArchiveRecoveryVersion(), 1);
    expect(await reopened.loadGlassEffectMode(), GlassEffectMode.liquid);
    expect(await reopened.loadLiquidGlassPreset(), LiquidGlassPreset.rich);
    expect(await reopened.loadGlassTuning(), tuning);
  });

  test('偏好文件损坏时回到默认全开与跟随系统', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));

    await File('${directory.path}${Platform.pathSeparator}ui_prefs.json')
        .writeAsString('{not json');

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadNotificationTypes(), TxnNotifyType.values.toSet());
    expect(await store.loadTheme(), ThemePreference.system);
    expect(await store.loadAutoRecognizePasswords(), isTrue);
    expect(await store.loadBillArchiveRecoveryVersion(), 0);
    expect(await store.loadGlassEffectMode(), GlassEffectMode.regular);
    expect(await store.loadLiquidGlassPreset(), LiquidGlassPreset.standard);
    expect(await store.loadGlassTuning(), GlassTuning.defaults);
  });

  test('旧玻璃档位迁移到常规或液态', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}ui_prefs.json',
    );

    await file.writeAsString('{"glassEffect":"off"}');
    expect(
      await FileUiPrefsStore(directory: directory).loadGlassEffectMode(),
      GlassEffectMode.regular,
    );

    await file.writeAsString('{"glassEffect":"frosted"}');
    expect(
      await FileUiPrefsStore(directory: directory).loadGlassEffectMode(),
      GlassEffectMode.regular,
    );

    await file.writeAsString('{"glassEffect":"liquid"}');
    expect(
      await FileUiPrefsStore(directory: directory).loadGlassEffectMode(),
      GlassEffectMode.liquid,
    );
  });

  test('iOS 引导完成时间落盘后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadIosOnboardingCompletedAt(), isNull);

    final completedAt = DateTime.utc(2026, 11, 15, 6, 30);
    await store.saveIosOnboardingCompletedAt(completedAt);

    final reopened = FileUiPrefsStore(directory: directory);
    expect(await reopened.loadIosOnboardingCompletedAt(), completedAt);

    // 保存其它偏好不能把引导完成标记冲掉。
    await reopened.saveTheme(ThemePreference.dark);
    expect(
      await FileUiPrefsStore(directory: directory)
          .loadIosOnboardingCompletedAt(),
      completedAt,
    );
  });

  test('Android 权限引导完成时间落盘后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadAndroidPermissionSetupCompletedAt(), isNull);

    final completedAt = DateTime.utc(2026, 11, 17, 2, 10);
    await store.saveAndroidPermissionSetupCompletedAt(completedAt);

    final reopened = FileUiPrefsStore(directory: directory);
    expect(await reopened.loadAndroidPermissionSetupCompletedAt(), completedAt);

    await reopened.saveTheme(ThemePreference.light);
    expect(
      await FileUiPrefsStore(directory: directory)
          .loadAndroidPermissionSetupCompletedAt(),
      completedAt,
    );
  });

  test('隐私同意与页面开关落盘后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadPrivacyConsent(), isNull);
    expect(await store.loadPrivacyDeclinedVersion(), isNull);
    expect(await store.loadPageReadEnabled(), isFalse);
    expect(await store.loadPageOcrEnabled(), isFalse);

    final consent = PrivacyConsent(
      policyVersion: privacyPolicyVersion,
      acceptedAt: DateTime.utc(2026, 11, 17, 8),
      sensitiveAcceptedAt: DateTime.utc(2026, 11, 17, 8, 1),
    );
    await store.savePrivacyConsent(consent);
    await store.savePageReadEnabled(true);
    await store.savePageOcrEnabled(true);

    final reopened = FileUiPrefsStore(directory: directory);
    final loaded = await reopened.loadPrivacyConsent();
    expect(loaded?.policyVersion, privacyPolicyVersion);
    expect(loaded?.acceptedAt, DateTime.utc(2026, 11, 17, 8));
    expect(loaded?.sensitiveAcceptedAt, DateTime.utc(2026, 11, 17, 8, 1));
    expect(await reopened.loadPageReadEnabled(), isTrue);
    expect(await reopened.loadPageOcrEnabled(), isTrue);

    await reopened.savePrivacyConsent(null);
    await reopened.savePrivacyDeclinedVersion(privacyPolicyVersion);
    final closed = FileUiPrefsStore(directory: directory);
    expect(await closed.loadPrivacyConsent(), isNull);
    expect(await closed.loadPrivacyDeclinedVersion(), privacyPolicyVersion);
  });

  test('记一笔加号的显示、位置与图标落盘后读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs_fab');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect((await store.loadFabSettings()).enabled, isTrue);

    const settings = FabSettings(
      enabled: false,
      x: 0.35,
      y: 0.72,
      icon: 'payments_rounded',
      size: 72,
      shape: FabShape.rounded,
    );
    await store.saveFabSettings(settings);

    final reopened = FileUiPrefsStore(directory: directory);
    final loaded = await reopened.loadFabSettings();
    expect(loaded.enabled, isFalse);
    expect(loaded.x, closeTo(0.35, 0.0001));
    expect(loaded.y, closeTo(0.72, 0.0001));
    expect(loaded.icon, 'payments_rounded');
    expect(loaded.size, 72);
    expect(loaded.shape, FabShape.rounded);
  });

  test('旧数据里的 visibility 枚举迁移为 enabled 开关', () async {
    final directory = await Directory.systemTemp.createTemp(
      'ui_prefs_fab_legacy',
    );
    addTearDown(() => directory.delete(recursive: true));

    Future<void> writeVisibility(String visibility) async {
      final file = File('${directory.path}/ui_prefs.json');
      await file.writeAsString('''
{
  "fabSettings": {"visibility": "$visibility", "x": 1, "y": 1}
}
''');
    }

    await writeVisibility('hidden');
    expect(
      (await FileUiPrefsStore(directory: directory).loadFabSettings()).enabled,
      isFalse,
    );

    await writeVisibility('always');
    expect(
      (await FileUiPrefsStore(directory: directory).loadFabSettings()).enabled,
      isTrue,
    );
  });

  test('页面骨架默认底部托盘，切换后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs_shell');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadPageShell(), PageShell.tray);

    await store.savePageShell(PageShell.topTabs);
    expect(
      await FileUiPrefsStore(directory: directory).loadPageShell(),
      PageShell.topTabs,
    );

    await store.savePageShell(PageShell.ios);
    expect(
      await FileUiPrefsStore(directory: directory).loadPageShell(),
      PageShell.ios,
    );
  });

  test('主题 id 落盘、清空后回到默认', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs_theme');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadThemeId(), isNull);
    await store.saveThemeId('ink');
    expect(await FileUiPrefsStore(directory: directory).loadThemeId(), 'ink');
    await store.saveThemeId(null);
    expect(await store.loadThemeId(), isNull);
  });
}
