import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/page_shell.dart';
import 'package:flowledger/domain/model/privacy.dart';
import 'package:flowledger/domain/model/txn_view_mode.dart';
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
    expect(await store.loadAutoOpenCaptureReview(), isFalse);
    expect(await store.loadBillArchiveRecoveryVersion(), 0);

    await store.saveNotificationTypes({TxnNotifyType.newTxn});
    await store.saveTheme(ThemePreference.dark);
    await store.saveAutoRecognizePasswords(false);
    await store.saveAutoOpenCaptureReview(true);
    await store.saveBillArchiveRecoveryVersion(1);
    await store.saveGlassEffectMode(GlassEffectMode.liquid);
    await store.saveLiquidGlassStrength(1.0);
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
    expect(await reopened.loadAutoOpenCaptureReview(), isTrue);
    expect(await reopened.loadBillArchiveRecoveryVersion(), 1);
    expect(await reopened.loadGlassEffectMode(), GlassEffectMode.liquid);
    expect(await reopened.loadLiquidGlassStrength(), 1.0);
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
    expect(await store.loadAutoOpenCaptureReview(), isFalse);
    expect(await store.loadBillArchiveRecoveryVersion(), 0);
    expect(await store.loadGlassEffectMode(), GlassEffectMode.regular);
    expect(await store.loadLiquidGlassStrength(), defaultLiquidGlassStrength);
    expect(await store.loadGlassTuning(), GlassTuning.defaults);
  });

  test('旧版通知列表迁移时新增的「未识别流水」默认开启', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}ui_prefs.json',
    );
    // v1 只有三种通知，没有版本号。
    await file.writeAsString('{"notifications":["newTxn"]}');

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadNotificationTypes(), {
      TxnNotifyType.newTxn,
      TxnNotifyType.captureMissed,
    });

    // 用户主动关掉之后，保存的列表里没有再出现，重新读取也不会被默认打开。
    await store.saveNotificationTypes({TxnNotifyType.newTxn});
    final reopened = FileUiPrefsStore(directory: directory);
    expect(await reopened.loadNotificationTypes(), {TxnNotifyType.newTxn});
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

  test('流水页形态默认明细，切换后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('ui_prefs_txns');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadTxnsViewMode(), TxnViewMode.detail);

    await store.saveTxnsViewMode(TxnViewMode.summary);
    expect(
      await FileUiPrefsStore(directory: directory).loadTxnsViewMode(),
      TxnViewMode.summary,
    );

    await store.saveTxnsViewMode(TxnViewMode.detail);
    expect(
      await FileUiPrefsStore(directory: directory).loadTxnsViewMode(),
      TxnViewMode.detail,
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
