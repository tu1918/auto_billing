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
      rangeDays: 180,
      wechatZipPassword: '123456',
      pouchZipPassword: '654321',
    );

    await useCase.save(settings);
    final loaded = await useCase.load();

    expect(loaded, isNotNull);
    expect(loaded!.account.username, 'me@qq.com');
    expect(loaded.account.password, 'auth-code');
    expect(loaded.rangeDays, 180);
    expect(loaded.wechatZipPassword, '123456');
    expect(loaded.alipayZipPassword, isNull);
    expect(loaded.pouchZipPassword, '654321');

    await useCase.clear();
    expect(await useCase.load(), isNull);
  });

  test('坏掉的配置当成未配置，不让界面崩', () async {
    final store = MemorySecureStore();
    store.values[mailSettingsKey] = '{not json';
    expect(await MailSettingsUseCase(store: store).load(), isNull);
  });
}
