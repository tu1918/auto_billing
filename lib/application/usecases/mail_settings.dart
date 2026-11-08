import 'dart:convert';

import '../../core/mail_account.dart';
import '../../ports/secure_store.dart';

const mailSettingsKey = 'mail_settings';

final class MailSettingsUseCase {
  const MailSettingsUseCase({required this.store});

  final SecureStore store;

  Future<MailSettings?> load() async {
    final raw = await store.read(mailSettingsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      return MailSettings.fromJson(
        json.map((key, value) => MapEntry(key! as String, value)),
      );
    } catch (_) {
      // 配置损坏时按未配置处理，界面可以重新填写。
      return null;
    }
  }

  Future<void> save(MailSettings settings) =>
      store.write(mailSettingsKey, jsonEncode(settings.toJson()));

  Future<void> clear() => store.delete(mailSettingsKey);
}
