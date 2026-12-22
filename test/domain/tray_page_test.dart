import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/domain/model/tray_page.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';

void main() {
  test('resolveTrayPages 默认首页 + 收入、分配、往来', () {
    expect(resolveTrayPages(null), const [
      TrayPage.home,
      TrayPage.income,
      TrayPage.allocation,
      TrayPage.debts,
    ]);
  });

  test('resolveTrayPages 空集只剩首页', () {
    expect(resolveTrayPages(const {}), const [TrayPage.home]);
  });

  test('resolveTrayPages 按固定顺序排列并按账户开关过滤', () {
    expect(
      resolveTrayPages(
        const {TrayPage.settings, TrayPage.income, TrayPage.accounts},
        accountsEnabled: false,
      ),
      const [TrayPage.home, TrayPage.income, TrayPage.settings],
    );
  });

  test('界面偏好区分未配置默认与显式清空', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.trayPages, TrayPage.defaults);

    await prefs.setTrayPages(const {});
    expect(prefs.trayPages, isEmpty);

    final reloaded = UiPrefsUseCase(store: store);
    await reloaded.load();
    expect(reloaded.trayPages, isEmpty);
  });

  test('界面偏好里的未知页面名被丢弃', () async {
    final store = MemoryUiPrefsStore()
      ..trayPages = {TrayPage.income, TrayPage.accounts};
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.trayPages, const {TrayPage.income, TrayPage.accounts});
  });

  test('文件存储：未配置返回 null，旧 trayPages 自动迁移', () async {
    final directory = await Directory.systemTemp.createTemp('tray-prefs');
    addTearDown(() => directory.delete(recursive: true));
    final store = FileUiPrefsStore(directory: directory);
    expect(await store.loadTrayPages(), isNull);

    final file = File(
      '${directory.path}${Platform.pathSeparator}ui_prefs.json',
    );
    await file.writeAsString(
      jsonEncode({
        'trayPages': ['debts', 'accounts', 'plans', 'recurring'],
      }),
    );
    expect(
      await store.loadTrayPages(),
      const {
        TrayPage.income,
        TrayPage.allocation,
        TrayPage.debts,
        TrayPage.accounts,
      },
    );

    await store.saveTrayPages(const {});
    expect(await store.loadTrayPages(), isEmpty);
  });
}