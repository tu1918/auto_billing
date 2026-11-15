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

/// 邮箱导入的完整配置：账号 + 扫描窗口。
/// 解压密码不再按来源长期记住——每次导出都会生成新密码，
/// 由用户在「获取账单」之后逐份填写。
final class MailSettings {
  const MailSettings({required this.account, this.rangeDays = 90});

  static const allowedRangeDays = <int>[30, 90, 180, 365];

  final MailboxAccount account;
  final int rangeDays;

  MailSettings copyWith({MailboxAccount? account, int? rangeDays}) =>
      MailSettings(
        account: account ?? this.account,
        rangeDays: rangeDays ?? this.rangeDays,
      );

  Map<String, Object?> toJson() => {
        'account': account.toJson(),
        'rangeDays': rangeDays,
      };

  static MailSettings fromJson(Map<String, Object?> json) => MailSettings(
        account: MailboxAccount.fromJson(
          (json['account'] as Map<Object?, Object?>? ?? const {})
              .map((key, value) => MapEntry(key! as String, value)),
        ),
        rangeDays: json['rangeDays'] as int? ?? 90,
      );
}
