import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

    final reopened = FileUiPrefsStore(directory: directory);
    expect(await reopened.loadNotificationTypes(), {TxnNotifyType.newTxn});
    expect(await reopened.loadTheme(), ThemePreference.dark);
    expect(await reopened.loadAutoRecognizePasswords(), isFalse);
    expect(await reopened.loadBillArchiveRecoveryVersion(), 1);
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
    expect(
      await reopened.loadAndroidPermissionSetupCompletedAt(),
      completedAt,
    );

    await reopened.saveTheme(ThemePreference.light);
    expect(
      await FileUiPrefsStore(directory: directory)
          .loadAndroidPermissionSetupCompletedAt(),
      completedAt,
    );
  });
}
