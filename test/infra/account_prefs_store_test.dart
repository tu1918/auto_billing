import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/store/account_prefs_store.dart';

void main() {
  test('忽略名单落盘后能被新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('account_prefs');
    addTearDown(() => directory.delete(recursive: true));

    final store = FileAccountPrefsStore(directory: directory);
    expect(await store.loadIgnored(), isEmpty);

    await store.saveIgnored({'acct:抖音零钱', 'acct:抖音余额'});

    final reopened = FileAccountPrefsStore(directory: directory);
    expect(await reopened.loadIgnored(), {'acct:抖音零钱', 'acct:抖音余额'});

    await reopened.saveIgnored({'acct:抖音余额'});
    expect(await store.loadIgnored(), {'acct:抖音余额'});
  });

  test('偏好文件损坏时按没有忽略处理', () async {
    final directory = await Directory.systemTemp.createTemp('account_prefs');
    addTearDown(() => directory.delete(recursive: true));

    await File(
      '${directory.path}${Platform.pathSeparator}account_prefs.json',
    ).writeAsString('{not json');

    final store = FileAccountPrefsStore(directory: directory);
    expect(await store.loadIgnored(), isEmpty);
  });
}
