/// 邮箱服务商的 IMAP 连接预设。凭据不在这里，只放公开的连接参数。
final class MailProviderPreset {
  const MailProviderPreset({
    required this.id,
    required this.label,
    required this.host,
    required this.setupHint,
    this.port = 993,
  });

  final String id;
  final String label;
  final String host;
  final int port;
  final String setupHint;

  bool get isCustom => id == 'custom';
}

const mailProviderPresets = <MailProviderPreset>[
  MailProviderPreset(
    id: 'qq',
    label: 'QQ 邮箱',
    host: 'imap.qq.com',
    setupHint: '在 QQ 邮箱网页版「设置 → 账号」开启 IMAP，并生成授权码；密码处填授权码。',
  ),
  MailProviderPreset(
    id: '163',
    label: '163 邮箱',
    host: 'imap.163.com',
    setupHint: '在 163 邮箱网页版「设置 → POP3/SMTP/IMAP」开启 IMAP，并生成授权码。',
  ),
  MailProviderPreset(
    id: '126',
    label: '126 邮箱',
    host: 'imap.126.com',
    setupHint: '在 126 邮箱网页版「设置 → POP3/SMTP/IMAP」开启 IMAP，并生成授权码。',
  ),
  MailProviderPreset(
    id: 'gmail',
    label: 'Gmail',
    host: 'imap.gmail.com',
    setupHint: 'Gmail 需要先开启两步验证，再创建「应用专用密码」；不要填登录密码。',
  ),
  MailProviderPreset(
    id: 'outlook',
    label: 'Outlook',
    host: 'outlook.office365.com',
    setupHint: 'Outlook 部分账号已禁用密码登录；若提示登录失败，请改用应用密码或换一个邮箱。',
  ),
  MailProviderPreset(
    id: 'icloud',
    label: 'iCloud',
    host: 'imap.mail.me.com',
    setupHint: 'iCloud 需要在 Apple ID 安全设置中生成「App 专用密码」。',
  ),
  MailProviderPreset(
    id: 'custom',
    label: '自定义',
    host: '',
    setupHint: '填写邮箱服务商的 IMAP 服务器地址，端口固定使用 993（TLS）。',
  ),
];

MailProviderPreset mailProviderById(String id) =>
    mailProviderPresets.firstWhere(
      (preset) => preset.id == id,
      orElse: () => mailProviderPresets.last,
    );
