import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/ports/secure_store.dart';

final class MemorySecureStore implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<void> deleteAll() async => values.clear();
}

void main() {
  test('邮箱配置写入加密存储并能读回', () async {
    final store = MemorySecureStore();
    final useCase = MailSettingsUseCase(store: store);
    const settings = MailSettings(
      account: MailboxAccount(
        providerId: 'qq',
        host: 'imap.qq.com',
        username: 'me@qq.com',
        password: 'auth-code',
      ),
      rangeDays: 15,
      rangeCustom: true,
    );

    await useCase.save(settings);
    final loaded = await useCase.load();

    expect(loaded, isNotNull);
    expect(loaded!.account.username, 'me@qq.com');
    expect(loaded.account.password, 'auth-code');
    expect(loaded.rangeDays, 15);
    expect(loaded.rangeCustom, isTrue);

    await useCase.clear();
    expect(await useCase.load(), isNull);
  });

  test('旧配置的收取范围不在新选项里时回落到 7 天', () async {
    final store = MemorySecureStore();
    store.values[mailSettingsKey] = jsonEncode({
      'account': {
        'providerId': 'qq',
        'host': 'imap.qq.com',
        'port': 993,
        'username': 'me@qq.com',
        'password': 'auth-code',
      },
      'rangeDays': 90,
    });

    final loaded = await MailSettingsUseCase(store: store).load();

    expect(loaded, isNotNull);
    expect(loaded!.rangeDays, MailSettings.fallbackRangeDays);
    expect(loaded.rangeCustom, isFalse);
  });

  test('未配置过范围时默认只看最近 1 天', () async {
    final store = MemorySecureStore();
    store.values[mailSettingsKey] = jsonEncode({
      'account': {
        'providerId': 'qq',
        'host': 'imap.qq.com',
        'port': 993,
        'username': 'me@qq.com',
        'password': 'auth-code',
      },
    });

    final loaded = await MailSettingsUseCase(store: store).load();

    expect(loaded!.rangeDays, MailSettings.defaultRangeDays);
    expect(loaded.rangeCustom, isFalse);
  });

  test('坏掉的配置当成未配置，不让界面崩', () async {
    final store = MemorySecureStore();
    store.values[mailSettingsKey] = '{not json';
    expect(await MailSettingsUseCase(store: store).load(), isNull);
  });
}
