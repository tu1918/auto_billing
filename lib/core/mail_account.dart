import 'mail_provider.dart';

/// IMAP 账号。密码字段只允许存在于内存和系统加密存储里。
final class MailboxAccount {
  const MailboxAccount({
    required this.providerId,
    required this.host,
    required this.username,
    required this.password,
    this.port = 993,
  });

  final String providerId;
  final String host;
  final int port;
  final String username;
  final String password;

  bool get isComplete =>
      host.trim().isNotEmpty &&
      port > 0 &&
      username.contains('@') &&
      password.isNotEmpty;

  MailProviderPreset get provider => mailProviderById(providerId);

  Map<String, Object?> toJson() => {
        'providerId': providerId,
        'host': host,
        'port': port,
        'username': username,
        'password': password,
      };

  static MailboxAccount fromJson(Map<String, Object?> json) => MailboxAccount(
        providerId: json['providerId'] as String? ?? 'custom',
        host: json['host'] as String? ?? '',
        port: json['port'] as int? ?? 993,
        username: json['username'] as String? ?? '',
        password: json['password'] as String? ?? '',
      );
}

/// 邮箱导入的完整配置：账号 + 扫描窗口 + 各来源上次成功的解压密码。
final class MailSettings {
  const MailSettings({
    required this.account,
    this.rangeDays = 90,
    this.wechatZipPassword,
    this.alipayZipPassword,
  });

  static const allowedRangeDays = <int>[30, 90, 180, 365];

  final MailboxAccount account;
  final int rangeDays;
  final String? wechatZipPassword;
  final String? alipayZipPassword;

  MailSettings copyWith({
    MailboxAccount? account,
    int? rangeDays,
    String? wechatZipPassword,
    String? alipayZipPassword,
    bool clearWechatZipPassword = false,
    bool clearAlipayZipPassword = false,
  }) =>
      MailSettings(
        account: account ?? this.account,
        rangeDays: rangeDays ?? this.rangeDays,
        wechatZipPassword: clearWechatZipPassword
            ? null
            : (wechatZipPassword ?? this.wechatZipPassword),
        alipayZipPassword: clearAlipayZipPassword
            ? null
            : (alipayZipPassword ?? this.alipayZipPassword),
      );

  Map<String, Object?> toJson() => {
        'account': account.toJson(),
        'rangeDays': rangeDays,
        'wechatZipPassword': wechatZipPassword,
        'alipayZipPassword': alipayZipPassword,
      };

  static MailSettings fromJson(Map<String, Object?> json) => MailSettings(
        account: MailboxAccount.fromJson(
          (json['account'] as Map<Object?, Object?>? ?? const {})
              .map((key, value) => MapEntry(key! as String, value)),
        ),
        rangeDays: json['rangeDays'] as int? ?? 90,
        wechatZipPassword: json['wechatZipPassword'] as String?,
        alipayZipPassword: json['alipayZipPassword'] as String?,
      );
}
